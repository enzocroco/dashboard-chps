import AppKit
import Foundation
import Observation
import SwiftData

/// Intégration Moodle URCA côté interface : identifiants (trousseau), données affichées,
/// import des échéances en devoirs (puis Google Calendar), téléchargements vers les fichiers de l'UE, dépôts.
@MainActor
@Observable
final class MoodleService {
    enum Status: Equatable {
        case disconnected
        case connecting
        case connected
        case failed(String)
    }

    private(set) var status: Status = .disconnected
    private(set) var username: String?
    private(set) var isRefreshing = false
    private(set) var lastRefresh: Date?
    /// Erreur non bloquante de la dernière actualisation (une partie des données a pu être lue).
    private(set) var lastError: String?

    private(set) var courses: [MoodleCourse] = []
    private(set) var deadlines: [MoodleDeadline] = []
    private(set) var undated: [MoodleUndatedAssignment] = []
    private(set) var isLoadingUndated = false
    private(set) var notifications: [MoodleNotification] = []
    private(set) var overviewGrades: [Int: String] = [:]
    /// Ressources en cours de téléchargement (id de l'activité).
    private(set) var downloading: Set<String> = []
    /// Ressources déjà téléchargées (lien de l'activité), mémorisées entre deux lancements.
    private(set) var downloaded: Set<String>

    /// Importer automatiquement les échéances des cours rattachés à une UE.
    var autoImport: Bool { didSet { defaults.set(autoImport, forKey: Keys.autoImport) } }

    var isConnected: Bool { username != nil }
    var unreadCount: Int { notifications.filter { !$0.isRead }.count }

    private enum Keys {
        static let autoImport = "moodle.autoImport"
        static let importedKeys = "moodle.importedKeys"
        static let downloaded = "moodle.downloaded"
        static let keychainAccount = "moodle.cas"
    }

    private let client = MoodleClient()
    private let context: ModelContext
    private let sync: CalendarSyncEngine
    private let library: FileLibrary
    private let defaults: UserDefaults
    /// Échéances déjà importées une fois : un devoir supprimé par l'utilisateur n'est pas recréé.
    private var importedKeys: Set<String> { didSet { defaults.set(Array(importedKeys), forKey: Keys.importedKeys) } }
    private var undatedTask: Task<Void, Never>?
    /// Le repérage des devoirs sans date ouvre chaque page de devoir : au plus toutes les 6 h, sauf actualisation manuelle.
    private var lastUndatedScan: Date?

    init(context: ModelContext, sync: CalendarSyncEngine, library: FileLibrary, defaults: UserDefaults = .standard) {
        self.context = context
        self.sync = sync
        self.library = library
        self.defaults = defaults
        autoImport = defaults.object(forKey: Keys.autoImport) as? Bool ?? true
        importedKeys = Set(defaults.stringArray(forKey: Keys.importedKeys) ?? [])
        downloaded = Set(defaults.stringArray(forKey: Keys.downloaded) ?? [])
    }

    // MARK: Connexion

    private func storedCredentials() -> MoodleCredentials? {
        guard let data = Keychain.load(account: Keys.keychainAccount) else { return nil }
        return try? JSONDecoder().decode(MoodleCredentials.self, from: data)
    }

    /// Lancement : reprend les identifiants du trousseau, sans réseau.
    func restore() async {
        guard username == nil, let credentials = storedCredentials() else { return }
        await client.use(credentials)
        username = credentials.username
        status = .connected
    }

    /// Teste les identifiants auprès du CAS, puis les enregistre dans le trousseau (équivalent de `npm run setup`).
    @discardableResult
    func connect(username rawUsername: String, password: String) async -> Bool {
        let credentials = MoodleCredentials(username: rawUsername.trimmingCharacters(in: .whitespacesAndNewlines),
                                            password: password)
        guard !credentials.username.isEmpty, !credentials.password.isEmpty else {
            status = .failed("Saisis ton identifiant et ton mot de passe URCA.")
            return false
        }
        let previous = storedCredentials()
        status = .connecting
        await client.use(credentials)
        do {
            try await client.check()
            try Keychain.save(try JSONEncoder().encode(credentials), account: Keys.keychainAccount)
            username = credentials.username
            status = .connected
            await refresh()
            return true
        } catch {
            // Les anciens identifiants, s'ils existaient, restent en service.
            await client.use(previous)
            if previous == nil { username = nil }
            status = .failed(error.localizedDescription)
            return false
        }
    }

    func disconnect() async {
        Keychain.delete(account: Keys.keychainAccount)
        undatedTask?.cancel()
        await client.use(nil)
        username = nil
        status = .disconnected
        courses = []
        deadlines = []
        undated = []
        notifications = []
        overviewGrades = [:]
        lastRefresh = nil
        lastError = nil
        lastUndatedScan = nil
        isLoadingUndated = false
    }

    // MARK: Actualisation

    func runPeriodically(every interval: Duration = .seconds(1800)) async {
        await restore()
        while !Task.isCancelled {
            if isConnected, case .connected = status { await refresh(manual: false) }
            try? await Task.sleep(for: interval)
        }
    }

    /// `manual` : demandée par l'utilisateur (bouton, ⌘R), relance aussi le repérage des devoirs sans date.
    func refresh(manual: Bool = true) async {
        guard isConnected, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await client.clearCache()

        // Les cours d'abord : ils ouvrent la session (une seule connexion CAS).
        do {
            courses = try await client.courses(forceRefresh: true)
        } catch {
            handle(error)
            return
        }
        let client = client
        async let deadlineResult = Self.capture { try await client.deadlines() }
        async let notificationResult = Self.capture { try await client.notifications() }
        async let gradeResult = Self.capture { try await client.gradeOverview() }

        var errors: [String] = []
        switch await deadlineResult {
        case .success(let value): deadlines = value
        case .failure(let message): errors.append(message)
        }
        switch await notificationResult {
        case .success(let value): notifications = value
        case .failure(let message): errors.append(message)
        }
        switch await gradeResult {
        case .success(let value): overviewGrades = value
        case .failure(let message): errors.append(message)
        }

        status = .connected
        lastError = errors.first
        lastRefresh = .now
        importDeadlines()
        if manual || lastUndatedScan.map({ Date.now.timeIntervalSince($0) > 6 * 3600 }) ?? true {
            loadUndated()
        }
    }

    private func loadUndated() {
        undatedTask?.cancel()
        isLoadingUndated = true
        let client = client
        undatedTask = Task { [weak self] in
            let result = await Self.capture { try await client.undatedAssignments(forceRefresh: true) }
            guard let self, !Task.isCancelled else { return }
            if case .success(let list) = result {
                self.undated = list
                self.lastUndatedScan = .now
            }
            self.isLoadingUndated = false
        }
    }

    private func handle(_ error: Error) {
        if let moodle = error as? MoodleError, moodle.isAuthFailure {
            status = .failed(moodle.localizedDescription)
        } else {
            lastError = error.localizedDescription
        }
    }

    enum Outcome<T: Sendable>: Sendable {
        case success(T)
        case failure(String)
    }

    nonisolated static func capture<T: Sendable>(_ operation: @Sendable () async throws -> T) async -> Outcome<T> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    // MARK: Cours ↔ UE

    func course(for moodleID: Int?) -> MoodleCourse? {
        guard let moodleID else { return nil }
        return courses.first { $0.id == moodleID }
    }

    func linkedCourse(for moodleID: Int?, in list: [Course]) -> Course? {
        guard let moodleID else { return nil }
        return list.first { $0.moodleCourseID == moodleID }
    }

    /// Rattache un cours Moodle à une UE (une UE ↔ un cours), puis importe ses échéances.
    func link(_ moodleID: Int?, to course: Course) {
        if let moodleID {
            let all = (try? context.fetch(FetchDescriptor<Course>())) ?? []
            for other in all where other.moodleCourseID == moodleID && other.code != course.code {
                other.moodleCourseID = nil
            }
        }
        course.moodleCourseID = moodleID
        try? context.save()
        importDeadlines()
    }

    /// UE probable pour un cours Moodle : code ou intitulé retrouvé dans son nom (une seule candidate).
    func suggestedCourse(for moodle: MoodleCourse, in list: [Course]) -> Course? {
        let haystack = MoodleText.fold("\(moodle.fullName) \(moodle.shortName)")
        let compact = haystack.filter { $0.isLetter || $0.isNumber }
        let candidates = list.filter { course in
            guard course.moodleCourseID == nil else { return false }
            let code = MoodleText.fold(course.code).filter { $0.isLetter || $0.isNumber }
            let title = MoodleText.fold(course.title)
            return (code.count >= 4 && compact.contains(code)) || (title.count >= 6 && haystack.contains(title))
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    // MARK: Échéances → devoirs

    func assignment(for deadline: MoodleDeadline) -> Assignment? {
        let key: String? = deadline.key
        let descriptor = FetchDescriptor<Assignment>(predicate: #Predicate { $0.moodleKey == key })
        return try? context.fetch(descriptor).first
    }

    /// Crée les devoirs des nouvelles échéances (cours rattachés) et met à jour les dates déplacées dans Moodle.
    func importDeadlines() {
        let courses = (try? context.fetch(FetchDescriptor<Course>())) ?? []
        let byMoodleID = Dictionary(courses.compactMap { course in course.moodleCourseID.map { ($0, course) } },
                                    uniquingKeysWith: { first, _ in first })
        let imported = ((try? context.fetch(FetchDescriptor<Assignment>(predicate: #Predicate { $0.moodleKey != nil }))) ?? [])
        let byKey = Dictionary(imported.compactMap { item in item.moodleKey.map { ($0, item) } },
                               uniquingKeysWith: { first, _ in first })

        for deadline in deadlines {
            if let existing = byKey[deadline.key] {
                if existing.moodleDueDate != deadline.dueDate {
                    existing.moodleDueDate = deadline.dueDate
                    if existing.dueDate != deadline.dueDate {
                        existing.dueDate = deadline.dueDate
                        sync.assignmentDidChange(existing)
                    }
                }
                continue
            }
            guard autoImport, !importedKeys.contains(deadline.key),
                  let courseID = deadline.courseID, let course = byMoodleID[courseID] else { continue }
            create(from: deadline, in: course)
        }
        try? context.save()
    }

    /// Import explicite d'une échéance (même si elle avait été supprimée auparavant).
    func importDeadline(_ deadline: MoodleDeadline, into course: Course) {
        if let existing = assignment(for: deadline) {
            existing.course = course
            sync.assignmentDidChange(existing)
            return
        }
        create(from: deadline, in: course)
        try? context.save()
    }

    private func create(from deadline: MoodleDeadline, in course: Course) {
        let assignment = Assignment(
            title: deadline.name,
            kind: Self.kind(for: deadline.module),
            dueDate: deadline.dueDate,
            priority: .normal,
            submitURL: deadline.url?.absoluteString,
            instructions: deadline.isMidnight
                ? "Échéance Moodle à minuit : à rendre au plus tard la veille au soir."
                : "",
            syncToCalendar: sync.syncByDefault,
            reminderMinutes: sync.defaultReminderMinutes
        )
        assignment.moodleKey = deadline.key
        assignment.moodleDueDate = deadline.dueDate
        context.insert(assignment)
        assignment.course = course
        importedKeys.insert(deadline.key)
        sync.assignmentDidChange(assignment)
    }

    private static func kind(for module: String) -> AssignmentKind {
        switch module {
        case "quiz": .exam
        case "workshop": .project
        default: .submission
        }
    }

    // MARK: Contenu d'un cours

    func contents(of courseID: Int, forceRefresh: Bool = false) async throws -> [MoodleSection] {
        try await client.courseContents(courseID, forceRefresh: forceRefresh)
    }

    func grades(of courseID: Int) async throws -> [MoodleGradeLine] {
        try await client.courseGrades(courseID)
    }

    // MARK: Téléchargements

    /// PDF et images rejoignent les fichiers de l'UE (Vault) ; les autres formats vont dans Téléchargements/URCA/<UE>.
    func download(_ module: MoodleModule, into course: Course) async {
        guard let url = module.url, !downloading.contains(module.id) else { return }
        downloading.insert(module.id)
        defer { downloading.remove(module.id) }
        do {
            let file = try await client.download(url)
            defer { try? FileManager.default.removeItem(at: file.fileURL.deletingLastPathComponent()) }
            if FileLibraryTypes.isAccepted(file.fileURL) {
                let count = await library.importFiles([file.fileURL], into: course)
                guard count > 0 else { return }
            } else {
                let saved = try Self.saveToDownloads(file, folder: course.code)
                library.announce("\(file.name) enregistré dans Téléchargements/URCA/\(course.code)")
                NSWorkspace.shared.activateFileViewerSelecting([saved])
            }
            downloaded.insert(url.absoluteString)
            defaults.set(Array(downloaded), forKey: Keys.downloaded)
        } catch {
            library.announce("Téléchargement impossible : \(error.localizedDescription)")
        }
    }

    private static func saveToDownloads(_ file: MoodleClient.DownloadedFile, folder: String) throws -> URL {
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        let base = (FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? downloads)
        let directory = base.appendingPathComponent("URCA", isDirectory: true)
            .appendingPathComponent(MoodleClient.safeFileName(folder), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // N'écrase jamais un fichier existant : ajoute « (1) », « (2) »…
        let name = file.name as NSString
        var target = directory.appendingPathComponent(file.name)
        var index = 1
        while FileManager.default.fileExists(atPath: target.path) {
            let numbered = name.pathExtension.isEmpty
                ? "\(name) (\(index))"
                : "\(name.deletingPathExtension) (\(index)).\(name.pathExtension)"
            target = directory.appendingPathComponent(numbered)
            index += 1
        }
        try FileManager.default.copyItem(at: file.fileURL, to: target)
        return target
    }

    // MARK: Dépôt

    func prepareSubmission(assignment: URL, files: [URL], mode: MoodleSubmissionMode) async throws -> MoodleSubmissionPlan {
        try await client.prepareSubmission(assignment: assignment, files: files, mode: mode)
    }

    func submit(_ plan: MoodleSubmissionPlan, acceptStatement: Bool) async throws -> MoodleSubmissionResult {
        let result = try await client.submit(plan, acceptStatement: acceptStatement)
        if !result.isDraft {
            // Le devoir de l'app correspondant passe en « rendu ».
            let link = plan.pageURL.absoluteString
            let key: String? = "moodle:\(link)"
            let url: String? = link
            let descriptor = FetchDescriptor<Assignment>(predicate: #Predicate { $0.moodleKey == key || $0.submitURL == url })
            for assignment in (try? context.fetch(descriptor)) ?? [] where !assignment.isSubmitted {
                assignment.isSubmitted = true
            }
            try? context.save()
        }
        Task { await refresh() }
        return result
    }
}
