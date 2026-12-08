import Foundation
import Observation
import SwiftData

/// Orchestre la synchronisation :
/// 1. envoi des devoirs marqués « à synchroniser » vers le calendrier Google cible (création / mise à jour) ;
/// 2. suppression des événements des devoirs supprimés (pierres tombales) ;
/// 3. import des calendriers Google choisis et de l'emploi du temps ADE (.ics) dans `CachedEvent`.
///
/// Les appels réseau vivent dans des `actor` ; les modèles SwiftData ne sont touchés que sur le MainActor.
@MainActor
@Observable
final class CalendarSyncEngine {
    enum Status: Equatable {
        case idle
        case syncing
        case failed(String)
    }

    private(set) var status: Status = .idle
    private(set) var lastSync: Date?
    private(set) var isSignedIn = false
    private(set) var isConnecting = false
    private(set) var calendars: [GCalendar] = []

    // MARK: Préférences (UserDefaults ; les jetons sont dans le trousseau)

    var clientID: String { didSet { defaults.set(clientID, forKey: Keys.clientID) } }
    var targetCalendarID: String? {
        didSet {
            defaults.set(targetCalendarID, forKey: Keys.targetCalendar)
            if oldValue != nil, oldValue != targetCalendarID { markAllSyncedAssignmentsPending() }
        }
    }
    var importedCalendarIDs: Set<String> {
        didSet { defaults.set(Array(importedCalendarIDs), forKey: Keys.importedCalendars) }
    }
    var icsURL: String { didSet { defaults.set(icsURL, forKey: Keys.icsURL) } }
    var defaultReminderMinutes: Int { didSet { defaults.set(defaultReminderMinutes, forKey: Keys.reminder) } }
    var syncByDefault: Bool { didSet { defaults.set(syncByDefault, forKey: Keys.syncByDefault) } }

    var targetCalendar: GCalendar? { calendars.first { $0.id == targetCalendarID } }

    private enum Keys {
        static let clientID = "google.clientID"
        static let targetCalendar = "google.targetCalendar"
        static let importedCalendars = "google.importedCalendars"
        static let icsURL = "ics.url"
        static let reminder = "assignments.defaultReminder"
        static let syncByDefault = "assignments.syncByDefault"
    }

    /// Fenêtre d'import autour d'aujourd'hui.
    private let importPast: TimeInterval = 14 * 86_400
    private let importFuture: TimeInterval = 180 * 86_400

    private let context: ModelContext
    private let defaults: UserDefaults
    private let tokenStore = GoogleTokenStore()
    private let client: GoogleCalendarClient
    private let icsImporter = ICSImporter()
    private let signInFlow = GoogleSignInFlow()
    private var debounce: Task<Void, Never>?
    private var isRunning = false
    private var needsAnotherPass = false

    init(context: ModelContext, defaults: UserDefaults = .standard) {
        self.context = context
        self.defaults = defaults
        self.client = GoogleCalendarClient(tokens: tokenStore)
        clientID = defaults.string(forKey: Keys.clientID) ?? ""
        targetCalendarID = defaults.string(forKey: Keys.targetCalendar)
        importedCalendarIDs = Set(defaults.stringArray(forKey: Keys.importedCalendars) ?? [])
        icsURL = defaults.string(forKey: Keys.icsURL) ?? ""
        defaultReminderMinutes = defaults.object(forKey: Keys.reminder) as? Int ?? 1440
        syncByDefault = defaults.object(forKey: Keys.syncByDefault) as? Bool ?? true
    }

    // MARK: Connexion Google

    func restoreSession() async {
        isSignedIn = await tokenStore.isSignedIn
        if isSignedIn { await refreshCalendars() }
    }

    func connect() async {
        guard !isConnecting else { return }
        isConnecting = true
        defer { isConnecting = false }
        do {
            let grant = try await signInFlow.authorize(clientID: clientID)
            try await tokenStore.exchange(grant)
            isSignedIn = true
            await refreshCalendars()
            if targetCalendarID == nil {
                targetCalendarID = calendars.first(where: { $0.primary == true })?.id
            }
            await syncNow()
        } catch GoogleAuthError.cancelled {
            status = .idle
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func disconnect() async {
        await tokenStore.signOut()
        isSignedIn = false
        calendars = []
        removeCachedEvents { $0.source.hasPrefix("google:") }
        // Les devoirs restent marqués « à synchroniser » et repartiront à la prochaine connexion.
        for assignment in fetchAssignments() where assignment.syncToCalendar {
            assignment.googleEventID = nil
            assignment.googleCalendarID = nil
            assignment.syncState = .pending
        }
        try? context.save()
    }

    func refreshCalendars() async {
        do {
            calendars = try await client.calendars().sorted { lhs, rhs in
                if (lhs.primary ?? false) != (rhs.primary ?? false) { return lhs.primary ?? false }
                return lhs.summary.localizedCaseInsensitiveCompare(rhs.summary) == .orderedAscending
            }
        } catch {
            handleAuthFailure(error)
            status = .failed(error.localizedDescription)
        }
    }

    /// Crée un calendrier secondaire « Master CHPS » et en fait la cible des devoirs.
    func createDedicatedCalendar() async {
        do {
            let created = try await client.createCalendar(named: "Master CHPS")
            await refreshCalendars()
            targetCalendarID = created.id
            requestSync()
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    // MARK: Cycle de synchronisation

    /// Synchronisation différée (regroupe les modifications rapprochées).
    func requestSync() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    func runPeriodically(every interval: Duration = .seconds(900)) async {
        // Rattache tout de suite les cours déjà en cache aux UE existantes, même hors ligne.
        rematchEvents()
        await restoreSession()
        while !Task.isCancelled {
            await syncNow()
            try? await Task.sleep(for: interval)
        }
    }

    func syncNow() async {
        if isRunning {
            needsAnotherPass = true
            return
        }
        isRunning = true
        defer { isRunning = false }

        repeat {
            needsAnotherPass = false
            status = .syncing
            var errors: [String] = []

            if isSignedIn {
                errors += await processTombstones()
                errors += await pushAssignments()
                errors += await importGoogleCalendars()
            }
            if !icsURL.trimmingCharacters(in: .whitespaces).isEmpty {
                errors += await importICS()
            } else {
                removeCachedEvents { $0.source == "ics" }
            }

            try? context.save()
            lastSync = .now
            status = errors.first.map(Status.failed) ?? .idle
        } while needsAnotherPass
    }

    // MARK: Devoirs → Google

    /// À appeler après création / modification d'un devoir.
    func assignmentDidChange(_ assignment: Assignment) {
        assignment.updatedAt = .now
        if assignment.syncToCalendar {
            assignment.syncState = .pending
        } else {
            enqueueRemoteDeletion(for: assignment)
            assignment.syncState = .localOnly
        }
        try? context.save()
        requestSync()
    }

    /// À appeler avant de supprimer un devoir.
    func assignmentWillBeDeleted(_ assignment: Assignment) {
        enqueueRemoteDeletion(for: assignment)
        try? context.save()
        requestSync()
    }

    /// Une UE a changé (code, intitulé, couleur) : ses échéances doivent être republiées.
    func courseDidChange(_ course: Course) {
        for assignment in course.assignments where assignment.syncToCalendar {
            assignment.syncState = .pending
        }
        try? context.save()
        requestSync()
    }

    private func enqueueRemoteDeletion(for assignment: Assignment) {
        guard let eventID = assignment.googleEventID, let calendarID = assignment.googleCalendarID else { return }
        context.insert(CalendarTombstone(eventID: eventID, calendarID: calendarID))
        assignment.googleEventID = nil
        assignment.googleCalendarID = nil
    }

    private func markAllSyncedAssignmentsPending() {
        for assignment in fetchAssignments() where assignment.syncToCalendar {
            assignment.syncState = .pending
        }
        requestSync()
    }

    private func pushAssignments() async -> [String] {
        guard let targetCalendarID else {
            let waiting = fetchAssignments().filter { $0.syncToCalendar && $0.syncState != .synced }
            return waiting.isEmpty ? [] : ["Choisis un calendrier Google cible dans les Réglages."]
        }
        var errors: [String] = []
        let pending = fetchAssignments().filter { $0.syncToCalendar && $0.syncState != .synced }

        for assignment in pending {
            let payload = Self.payload(for: assignment)
            do {
                // Calendrier cible changé : l'ancien événement est supprimé, un nouveau est créé.
                if let eventID = assignment.googleEventID, let oldCalendar = assignment.googleCalendarID,
                   oldCalendar != targetCalendarID {
                    try await client.delete(eventID: eventID, calendarID: oldCalendar)
                    assignment.googleEventID = nil
                }

                let event: GEvent
                if let eventID = assignment.googleEventID {
                    do {
                        event = try await client.patch(eventID: eventID, payload, calendarID: targetCalendarID)
                    } catch let error as GoogleAPIError where error.isNotFound {
                        event = try await client.insert(payload, calendarID: targetCalendarID)
                    }
                } else {
                    event = try await client.insert(payload, calendarID: targetCalendarID)
                }
                assignment.googleEventID = event.id
                assignment.googleCalendarID = targetCalendarID
                assignment.syncState = .synced
                assignment.lastSyncError = nil
            } catch {
                handleAuthFailure(error)
                assignment.syncState = .failed
                assignment.lastSyncError = error.localizedDescription
                errors.append(error.localizedDescription)
            }
        }
        return errors
    }

    private func processTombstones() async -> [String] {
        let tombstones = (try? context.fetch(FetchDescriptor<CalendarTombstone>())) ?? []
        var errors: [String] = []
        for tombstone in tombstones {
            do {
                try await client.delete(eventID: tombstone.eventID, calendarID: tombstone.calendarID)
                context.delete(tombstone)
            } catch {
                handleAuthFailure(error)
                errors.append(error.localizedDescription)
            }
        }
        return errors
    }

    /// Corps d'événement pour un devoir. Examens et soutenances commencent à l'heure indiquée (2 h / 30 min) ;
    /// les autres types sont un créneau de 30 min qui se termine à l'échéance.
    static func payload(for assignment: Assignment) -> GEventPayload {
        let due = assignment.dueDate
        let (start, end): (Date, Date) = switch assignment.kind {
        case .exam: (due, due.addingTimeInterval(2 * 3600))
        case .defense: (due, due.addingTimeInterval(30 * 60))
        case .tp, .project, .submission: (due.addingTimeInterval(-30 * 60), due)
        }
        let code = assignment.course?.code
        let prefix = code.map { "[\($0)] " } ?? ""
        var description: [String] = []
        if let course = assignment.course { description.append("\(course.code) — \(course.title)") }
        description.append("Type : \(assignment.kind.rawValue) · Priorité : \(assignment.priority.name)")
        if let url = assignment.submitURL, !url.isEmpty { description.append("Rendu : \(url)") }
        if !assignment.instructions.isEmpty { description.append("\n\(assignment.instructions)") }
        description.append("\nCréé depuis Master CHPS.")

        let zone = TimeZone.current.identifier
        let reminders = assignment.reminderMinutes > 0
            ? [GEventPayload.Reminders.Override(method: "popup", minutes: min(assignment.reminderMinutes, 40_320))]
            : []
        return GEventPayload(
            summary: "\(prefix)\(assignment.kind.rawValue) · \(assignment.title)",
            description: description.joined(separator: "\n"),
            location: assignment.course?.rooms.first,
            start: .init(dateTime: RFC3339.string(start), timeZone: zone),
            end: .init(dateTime: RFC3339.string(end), timeZone: zone),
            colorId: assignment.course?.tint.googleColorID,
            reminders: .init(useDefault: false, overrides: reminders),
            extendedProperties: .init(private: [GEventPayload.marker: "assignment"])
        )
    }

    // MARK: Import

    private func importGoogleCalendars() async -> [String] {
        let now = Date.now
        let from = now.addingTimeInterval(-importPast)
        let to = now.addingTimeInterval(importFuture)
        var errors: [String] = []
        let candidates = courseCandidates()

        // Calendriers qui ne sont plus importés.
        let imported = importedCalendarIDs
        removeCachedEvents { event in
            event.source.hasPrefix("google:") && !imported.contains(String(event.source.dropFirst("google:".count)))
        }

        for calendarID in importedCalendarIDs {
            let name = calendars.first { $0.id == calendarID }?.summary ?? "Google"
            do {
                let events = try await client.events(calendarID: calendarID, from: from, to: to)
                let converted: [ImportedEvent] = events.compactMap { event in
                    guard event.status != "cancelled", !event.isCreatedByApp,
                          let start = Self.date(event.start), let end = Self.date(event.end) else { return nil }
                    let title = event.summary ?? "Sans titre"
                    return ImportedEvent(uid: "g:\(calendarID):\(event.id)", title: title,
                                         location: event.location ?? "", notes: event.description ?? "",
                                         start: start, end: end, isAllDay: event.start?.date != nil,
                                         courseCode: CourseMatcher.match(title, in: candidates))
                }
                upsert(converted, source: "google:\(calendarID)", calendarName: name, window: from...to)
            } catch {
                handleAuthFailure(error)
                errors.append("\(name) : \(error.localizedDescription)")
            }
        }
        return errors
    }

    private func importICS() async -> [String] {
        do {
            let events = try await icsImporter.fetch(icsURL)
            let candidates = courseCandidates()
            let converted = events.map { event in
                ImportedEvent(uid: "ics:\(event.uid)", title: event.summary, location: event.location,
                              notes: event.description, start: event.start, end: event.end, isAllDay: event.isAllDay,
                              courseCode: CourseMatcher.match("\(event.summary) \(event.description)", in: candidates))
            }
            upsert(converted, source: "ics", calendarName: "Emploi du temps", window: nil)
            return []
        } catch {
            return ["Emploi du temps : \(error.localizedDescription)"]
        }
    }

    private struct ImportedEvent {
        let uid: String
        let title: String
        let location: String
        let notes: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let courseCode: String?
    }

    /// Met à jour le cache d'une source et retire ce qui a disparu (dans la fenêtre importée).
    private func upsert(_ events: [ImportedEvent], source: String, calendarName: String, window: ClosedRange<Date>?) {
        let existing = ((try? context.fetch(FetchDescriptor<CachedEvent>())) ?? []).filter { $0.source == source }
        var byUID = Dictionary(existing.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()

        for event in events {
            seen.insert(event.uid)
            if let cached = byUID[event.uid] {
                cached.title = event.title
                cached.location = event.location
                cached.notes = event.notes
                cached.start = event.start
                cached.end = event.end
                cached.isAllDay = event.isAllDay
                cached.courseCode = event.courseCode
                cached.calendarName = calendarName
            } else {
                let cached = CachedEvent(uid: event.uid, source: source, calendarName: calendarName, title: event.title,
                                         location: event.location, notes: event.notes, start: event.start, end: event.end,
                                         isAllDay: event.isAllDay, courseCode: event.courseCode)
                context.insert(cached)
                byUID[event.uid] = cached
            }
        }
        for cached in existing where !seen.contains(cached.uid) {
            if let window, !window.contains(cached.start) { continue }
            context.delete(cached)
        }
    }

    /// Ré-applique le rattachement aux UE (après modification des mots-clés d'une UE).
    func rematchEvents() {
        let candidates = courseCandidates()
        for event in (try? context.fetch(FetchDescriptor<CachedEvent>())) ?? [] {
            let text = event.source == "ics" ? "\(event.title) \(event.notes)" : event.title
            event.courseCode = CourseMatcher.match(text, in: candidates)
        }
        try? context.save()
    }

    // MARK: Utilitaires

    private func courseCandidates() -> [CourseMatcher.Candidate] {
        ((try? context.fetch(FetchDescriptor<Course>())) ?? []).map {
            CourseMatcher.Candidate(code: $0.code, title: $0.title, keywords: $0.calendarKeywords)
        }
    }

    private func fetchAssignments() -> [Assignment] {
        (try? context.fetch(FetchDescriptor<Assignment>())) ?? []
    }

    private func removeCachedEvents(where predicate: (CachedEvent) -> Bool) {
        for event in (try? context.fetch(FetchDescriptor<CachedEvent>())) ?? [] where predicate(event) {
            context.delete(event)
        }
    }

    private func handleAuthFailure(_ error: any Error) {
        if case GoogleAuthError.notSignedIn = error { isSignedIn = false }
    }

    private static func date(_ time: GEvent.Time?) -> Date? {
        guard let time else { return nil }
        if let dateTime = time.dateTime { return RFC3339.date(dateTime) }
        if let day = time.date { return RFC3339.day(day) }
        return nil
    }
}

extension CourseTint {
    /// Couleurs d'événement Google (1–11) les plus proches des teintes de l'app.
    var googleColorID: String {
        switch self {
        case .sage: "2"   // Sauge
        case .slate: "8"  // Graphite
        case .sand: "5"   // Banane
        case .brick: "6"  // Mandarine
        case .plum: "3"   // Raisin
        case .teal: "7"   // Paon
        }
    }
}
