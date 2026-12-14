import AppKit
import Foundation
import Observation
import UserNotifications

/// Messagerie URCA côté interface : dossiers, liste, message ouvert, actions et relève périodique.
/// Réutilise l'identifiant URCA enregistré pour Moodle (même compte CAS).
@MainActor
@Observable
final class MailService {
    enum Status: Equatable {
        case disconnected
        case connecting
        case connected
        case failed(String)
    }

    private(set) var status: Status = .disconnected
    private(set) var folders: [MailFolder] = []
    private(set) var unread: [String: Int] = [:]
    private(set) var quotaPercent: Int?
    private(set) var quotaText: String?

    private(set) var mailbox = "INBOX"
    /// Première page de la boîte de réception, gardée à jour pour le tableau de bord.
    private(set) var recentInbox: [MailSummary] = []
    private(set) var lastCheck: Date?
    private(set) var messages: [MailSummary] = []
    private(set) var totalCount = 0
    private(set) var pageCount = 1
    private(set) var page = 1
    private(set) var isLoadingList = false
    private(set) var isLoadingMore = false
    private(set) var searchText = ""
    private var searchID: String?

    var selectedID: MailSummary.ID? {
        didSet { if selectedID != oldValue { Task { await openSelected() } } }
    }
    private(set) var openMessage: MailMessage?
    private(set) var isLoadingMessage = false
    private(set) var messageError: String?
    /// Message bref affiché en bas de l'écran (action réussie ou refusée).
    private(set) var toast: String?
    private(set) var busyAttachments: Set<String> = []

    var isConnected: Bool { status == .connected }
    var inboxUnread: Int { unread["INBOX"] ?? 0 }
    var currentFolder: MailFolder? { folders.first { $0.id == mailbox } }
    var canLoadMore: Bool { page < pageCount }
    var trashID: String? { folders.first { $0.role == .trash }?.id }
    var junkID: String? { folders.first { $0.role == .junk }?.id }
    var archiveID: String? { folders.first { $0.role == .archive }?.id }
    var draftsID: String? { folders.first { $0.role == .drafts }?.id }
    var selectedSummary: MailSummary? { messages.first { $0.id == selectedID } }

    private let client = RoundcubeClient()
    private var credentials: MoodleCredentials?
    private var listTask: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    /// Plus grand UID connu de la boîte de réception (détection des nouveaux messages).
    private var newestInboxUID: Int?
    private var notificationsAuthorized = false

    // MARK: Connexion

    /// Relit l'identifiant URCA (trousseau, partagé avec Moodle) et (re)connecte si besoin.
    func syncCredentials() async {
        let stored = Keychain.load(account: "moodle.cas").flatMap { try? JSONDecoder().decode(MoodleCredentials.self, from: $0) }
        guard stored != credentials else { return }
        credentials = stored
        await client.use(stored)
        reset()
        if stored != nil { await connect() } else { status = .disconnected }
    }

    func connect() async {
        guard credentials != nil else { status = .disconnected; return }
        status = .connecting
        do {
            let bootstrap = try await client.connect()
            folders = bootstrap.folders
            quotaPercent = bootstrap.quotaPercent
            quotaText = bootstrap.quotaText
            status = .connected
            await refreshUnread()
            await loadList()
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func reset() {
        folders = []
        unread = [:]
        messages = []
        recentInbox = []
        lastCheck = nil
        openMessage = nil
        selectedID = nil
        mailbox = "INBOX"
        searchText = ""
        searchID = nil
        newestInboxUID = nil
    }

    /// Relève toutes les 2 minutes : compteurs, nouveaux messages de la boîte de réception, notification.
    func runPeriodically(every interval: Duration = .seconds(120)) async {
        await syncCredentials()
        while !Task.isCancelled {
            try? await Task.sleep(for: interval)
            guard isConnected else { continue }
            await refreshUnread()
            await checkNewMail()
        }
    }

    // MARK: Liste

    func select(mailbox id: String) {
        guard id != mailbox || !searchText.isEmpty else { return }
        mailbox = id
        searchText = ""
        searchID = nil
        selectedID = nil
        openMessage = nil
        listTask?.cancel()
        listTask = Task { await loadList() }
    }

    /// Ouvre un message de la boîte de réception (depuis le tableau de bord).
    func reveal(_ summary: MailSummary) {
        if mailbox != "INBOX" || !searchText.isEmpty {
            mailbox = "INBOX"
            searchText = ""
            searchID = nil
            messages = recentInbox
            listTask?.cancel()
            listTask = Task { await loadList() }
        }
        selectedID = summary.id
    }

    func search(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != searchText else { return }
        searchText = trimmed
        searchID = nil
        listTask?.cancel()
        listTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await loadList()
        }
    }

    func reload() async {
        await refreshUnread()
        await loadList()
    }

    func loadList() async {
        isLoadingList = true
        defer { isLoadingList = false }
        let box = mailbox
        let query = searchText
        do {
            let result = try await client.list(mailbox: box, page: 1, query: query, searchID: nil)
            guard box == mailbox, query == searchText else { return }
            apply(result, replacing: true)
            if box == "INBOX", query.isEmpty {
                recentInbox = result.messages
                lastCheck = .now
            }
            if box == "INBOX", query.isEmpty { newestInboxUID = max(newestInboxUID ?? 0, result.messages.map(\.uid).max() ?? 0) }
            if let selectedID, !messages.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
        } catch {
            show(error)
        }
    }

    func loadMore() async {
        guard canLoadMore, !isLoadingMore, !isLoadingList else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let box = mailbox
        do {
            let result = try await client.list(mailbox: box, page: page + 1, query: searchText, searchID: searchID)
            guard box == mailbox else { return }
            apply(result, replacing: false)
        } catch {
            show(error)
        }
    }

    private func apply(_ result: MailListPage, replacing: Bool) {
        if replacing {
            messages = result.messages
        } else {
            let known = Set(messages.map(\.id))
            messages += result.messages.filter { !known.contains($0.id) }
        }
        totalCount = result.totalCount
        pageCount = result.pageCount
        page = result.page
        searchID = result.searchID
        unread.merge(result.unread) { $1 }
        if let percent = result.quotaPercent {
            quotaPercent = percent
            quotaText = result.quotaText
        }
    }

    func refreshUnread() async {
        guard let counts = try? await client.unreadCounts() else { return }
        unread.merge(counts) { $1 }
        updateDockBadge()
    }

    private func updateDockBadge() {
        NSApp?.dockTile.badgeLabel = inboxUnread > 0 ? String(inboxUnread) : nil
    }

    private func checkNewMail() async {
        guard let result = try? await client.list(mailbox: "INBOX", page: 1, query: nil, searchID: nil) else { return }
        let previous = newestInboxUID
        let fresh = result.messages.filter { !$0.isSeen && $0.uid > (previous ?? Int.max) }
        newestInboxUID = max(previous ?? 0, result.messages.map(\.uid).max() ?? 0)
        recentInbox = result.messages
        lastCheck = .now
        if mailbox == "INBOX", searchText.isEmpty, !isLoadingList {
            let selected = selectedID
            apply(result, replacing: true)
            selectedID = messages.contains(where: { $0.id == selected }) ? selected : nil
        }
        if !fresh.isEmpty { await notify(fresh) }
    }

    private func notify(_ fresh: [MailSummary]) async {
        guard !NSApp.isActive else { return }
        let center = UNUserNotificationCenter.current()
        if !notificationsAuthorized {
            notificationsAuthorized = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            guard notificationsAuthorized else { return }
        }
        let content = UNMutableNotificationContent()
        if fresh.count == 1, let mail = fresh.first {
            content.title = mail.peopleText
            content.body = mail.subject.isEmpty ? "(sans objet)" : mail.subject
        } else {
            content.title = "Messagerie URCA"
            content.body = "\(fresh.count) nouveaux messages"
        }
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: "mail-\(fresh.map(\.uid).max() ?? 0)", content: content, trigger: nil))
    }

    // MARK: Message ouvert

    private func openSelected() async {
        messageTask?.cancel()
        messageError = nil
        guard let summary = selectedSummary else {
            openMessage = nil
            return
        }
        messageTask = Task { await load(summary, allowRemote: false) }
    }

    func loadRemoteContent() {
        guard let summary = selectedSummary else { return }
        messageTask?.cancel()
        messageTask = Task { await load(summary, allowRemote: true) }
    }

    private func load(_ summary: MailSummary, allowRemote: Bool) async {
        isLoadingMessage = true
        defer { if selectedID == summary.id { isLoadingMessage = false } }
        do {
            let message = try await client.message(uid: summary.uid, mailbox: summary.mailbox, allowRemote: allowRemote)
            guard !Task.isCancelled, selectedID == summary.id else { return }
            openMessage = message
            if !summary.isSeen {
                update(summary.id) { $0.isSeen = true }
                unread[summary.mailbox] = max(0, (unread[summary.mailbox] ?? 1) - 1)
                updateDockBadge()
            }
        } catch {
            guard !Task.isCancelled, selectedID == summary.id else { return }
            openMessage = nil
            messageError = error.localizedDescription
        }
    }

    private func update(_ id: MailSummary.ID, _ change: (inout MailSummary) -> Void) {
        if let index = messages.firstIndex(where: { $0.id == id }) { change(&messages[index]) }
        if let index = recentInbox.firstIndex(where: { $0.id == id }) { change(&recentInbox[index]) }
    }

    // MARK: Actions

    func toggleSeen(_ summary: MailSummary) async {
        let seen = !summary.isSeen
        update(summary.id) { $0.isSeen = seen }
        unread[summary.mailbox] = max(0, (unread[summary.mailbox] ?? 0) + (seen ? -1 : 1))
        updateDockBadge()
        do {
            try await client.mark(uids: [summary.uid], mailbox: summary.mailbox, flag: seen ? .read : .unread)
        } catch {
            update(summary.id) { $0.isSeen = !seen }
            show(error)
        }
    }

    func toggleFlag(_ summary: MailSummary) async {
        let flagged = !summary.isFlagged
        update(summary.id) { $0.isFlagged = flagged }
        do {
            try await client.mark(uids: [summary.uid], mailbox: summary.mailbox, flag: flagged ? .flagged : .unflagged)
        } catch {
            update(summary.id) { $0.isFlagged = !flagged }
            show(error)
        }
    }

    func move(_ summary: MailSummary, to target: String) async {
        guard target != summary.mailbox else { return }
        await removing(summary) {
            try await self.client.move(uids: [summary.uid], from: summary.mailbox, to: target)
        }
        let name = folders.first { $0.id == target }?.name ?? target
        flash("Déplacé vers « \(name) »")
    }

    /// Hors corbeille : déplacement vers la corbeille. Dans la corbeille ou les indésirables : suppression définitive.
    func delete(_ summary: MailSummary) async {
        if let trashID, summary.mailbox != trashID, summary.mailbox != junkID {
            await removing(summary) { try await self.client.move(uids: [summary.uid], from: summary.mailbox, to: trashID) }
            flash("Placé dans la corbeille")
        } else {
            await removing(summary) { try await self.client.deletePermanently(uids: [summary.uid], mailbox: summary.mailbox) }
            flash("Supprimé définitivement")
        }
    }

    /// Retire la ligne tout de suite, la remet si le serveur refuse ; sélectionne la suivante.
    private func removing(_ summary: MailSummary, _ operation: @escaping () async throws -> Void) async {
        guard let index = messages.firstIndex(where: { $0.id == summary.id }) else { return }
        let wasSelected = selectedID == summary.id
        messages.remove(at: index)
        recentInbox.removeAll { $0.id == summary.id }
        totalCount = max(0, totalCount - 1)
        if !summary.isSeen { unread[summary.mailbox] = max(0, (unread[summary.mailbox] ?? 1) - 1) }
        if wasSelected { selectedID = messages[safe: index]?.id ?? messages.last?.id }
        do {
            try await operation()
            await refreshUnread()
        } catch {
            messages.insert(summary, at: min(index, messages.count))
            totalCount += 1
            show(error)
        }
    }

    func download(_ attachment: MailAttachment, of message: MailMessage, open: Bool) async {
        busyAttachments.insert(attachment.id)
        defer { busyAttachments.remove(attachment.id) }
        do {
            let temporary = try await client.downloadAttachment(uid: message.uid, mailbox: message.mailbox, attachment: attachment)
            if open {
                NSWorkspace.shared.open(temporary)
            } else {
                let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
                let target = Self.uniqueURL(downloads.appendingPathComponent(temporary.lastPathComponent))
                try FileManager.default.moveItem(at: temporary, to: target)
                NSWorkspace.shared.activateFileViewerSelecting([target])
                flash("« \(target.lastPathComponent) » enregistré dans Téléchargements")
            }
        } catch {
            show(error)
        }
    }

    private static func uniqueURL(_ url: URL) -> URL {
        var candidate = url
        var index = 2
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    func resource(_ pathAndQuery: String) async throws -> (data: Data, mimeType: String) {
        try await client.resource(pathAndQuery: pathAndQuery)
    }

    // MARK: Rédaction

    func compose(_ mode: MailComposeMode) async throws -> MailDraft {
        try await client.compose(mode)
    }

    func attach(_ file: URL, to draft: MailDraft) async throws -> ComposeAttachment {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > draft.maxFileSize {
            throw MailError.unexpected("« \(file.lastPathComponent) » dépasse la taille maximale de \(ByteCountFormatter.string(fromByteCount: Int64(draft.maxFileSize), countStyle: .file)).")
        }
        var attachment = try await client.attach(file: file, composeID: draft.composeID)
        attachment.sizeText = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        return attachment
    }

    func removeAttachment(_ attachment: ComposeAttachment, from draft: MailDraft) async throws {
        try await client.removeAttachment(id: attachment.id, composeID: draft.composeID)
    }

    func send(_ draft: MailDraft) async throws {
        _ = try await client.send(draft, saveOnly: false)
        flash("Message envoyé")
        await reload()
    }

    func saveDraft(_ draft: MailDraft) async throws -> String? {
        let id = try await client.send(draft, saveOnly: true)
        flash("Brouillon enregistré")
        return id
    }

    func autocomplete(_ text: String) async -> [String] {
        (try? await client.autocomplete(text)) ?? []
    }

    // MARK: Retour visuel

    func flash(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    func clearToast() { toast = nil }

    private func show(_ error: Error) {
        if let moodle = error as? MoodleError, case .rejected = moodle {
            status = .failed(moodle.localizedDescription)
        }
        flash(error.localizedDescription)
    }
}
