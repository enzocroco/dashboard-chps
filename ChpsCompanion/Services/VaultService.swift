import AppKit
import Foundation
import Observation

/// Connexion bidirectionnelle avec le Vault Obsidian :
/// accès persistant (marque-page sécurisé), index des notes, surveillance FSEvents, lecture / écriture.
@MainActor
@Observable
final class VaultService {
    private(set) var vaultURL: URL?
    private(set) var notes: [VaultNote] = []
    private(set) var folders: [String] = []
    private(set) var isIndexing = false
    private(set) var lastError: String?
    /// Incrémenté après chaque réindexation déclenchée par un changement sur disque.
    private(set) var revision = 0
    /// Chemins relatifs modifiés lors de la dernière révision.
    private(set) var changedPaths: Set<String> = []

    var attachmentsFolder: String {
        didSet { defaults.set(attachmentsFolder, forKey: Keys.attachments) }
    }

    var vaultName: String { vaultURL?.lastPathComponent ?? "" }
    var isConnected: Bool { vaultURL != nil }

    private enum Keys {
        static let bookmark = "vault.bookmark"
        static let attachments = "vault.attachmentsFolder"
    }

    private let defaults: UserDefaults
    private let indexer = VaultIndexer()
    private var watcher: FSEventsWatcher?
    private var watchTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        attachmentsFolder = defaults.string(forKey: Keys.attachments) ?? "Attachments/CHPS"
    }

    // MARK: Connexion

    func restore() async {
        do {
            guard let url = try BookmarkStore.resolveAndAccess(key: Keys.bookmark, defaults: defaults) else { return }
            await open(url)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func chooseVault() async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Utiliser ce Vault"
        panel.message = "Choisis le dossier racine de ton Vault Obsidian."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try BookmarkStore.save(url, key: Keys.bookmark, defaults: defaults)
            disconnect(keepBookmark: true)
            _ = url.startAccessingSecurityScopedResource()
            if !FileManager.default.fileExists(atPath: url.appendingPathComponent(".obsidian").path) {
                lastError = "Ce dossier ne contient pas de .obsidian : vérifie que c'est bien la racine du Vault."
            } else {
                lastError = nil
            }
            await open(url)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func disconnect(keepBookmark: Bool = false) {
        watchTask?.cancel()
        debounceTask?.cancel()
        pendingChanges = []
        watcher?.stop()
        watcher = nil
        vaultURL?.stopAccessingSecurityScopedResource()
        vaultURL = nil
        notes = []
        folders = []
        if !keepBookmark { BookmarkStore.remove(key: Keys.bookmark, defaults: defaults) }
    }

    private func open(_ url: URL) async {
        vaultURL = url
        await indexer.reset()
        await reindex(changed: [])

        let watcher = FSEventsWatcher(path: url.path)
        self.watcher = watcher
        let rootPath = url.standardizedFileURL.path
        watchTask = Task { [weak self] in
            for await batch in watcher.events {
                // Ignore la configuration d'Obsidian et les fichiers cachés.
                let relevant = batch
                    .map { VaultIndexer.relativePath(of: URL(fileURLWithPath: $0), rootPath: rootPath) }
                    .filter { !$0.split(separator: "/").contains(where: { $0.hasPrefix(".") }) }
                guard !relevant.isEmpty else { continue }
                self?.scheduleReindex(relevant)
            }
        }
    }

    private var pendingChanges = Set<String>()
    private var debounceTask: Task<Void, Never>?

    /// Regroupe les rafales d'événements (Obsidian écrit souvent plusieurs fois de suite).
    private func scheduleReindex(_ paths: [String]) {
        pendingChanges.formUnion(paths)
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            let changed = pendingChanges
            pendingChanges = []
            await reindex(changed: changed)
        }
    }

    private func reindex(changed: Set<String>) async {
        guard let vaultURL else { return }
        isIndexing = true
        let snapshot = await indexer.index(root: vaultURL)
        notes = snapshot.notes
        folders = snapshot.folders
        changedPaths = changed
        revision += 1
        isIndexing = false
    }

    // MARK: Notes d'une UE

    static func tag(for course: Course) -> String { "chps/\(course.code.lowercased())" }

    /// Notes du dossier associé, la note index et les notes taguées `#chps/<code>`.
    func notes(for course: Course) -> [VaultNote] {
        let tag = Self.tag(for: course)
        let folder = course.vaultFolder.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        return notes.filter { note in
            note.path == course.vaultIndexNote
                || (folder.map { note.path.hasPrefix($0) } ?? false)
                || note.tags.contains(tag)
        }
        .sorted { lhs, rhs in
            if lhs.path == course.vaultIndexNote { return true }
            if rhs.path == course.vaultIndexNote { return false }
            return lhs.modified > rhs.modified
        }
    }

    func note(at path: String) -> VaultNote? { notes.first { $0.path == path } }

    /// Résout un `[[wikilink]]` : chemin exact, puis nom de fichier (insensible à la casse).
    func resolve(wikilink target: String) -> VaultNote? {
        let wanted = target.lowercased().replacingOccurrences(of: ".md", with: "")
        return notes.first { $0.path.lowercased().replacingOccurrences(of: ".md", with: "") == wanted }
            ?? notes.first { $0.baseName.lowercased() == (wanted as NSString).lastPathComponent }
    }

    // MARK: Lecture / écriture

    func url(for relativePath: String) -> URL? {
        vaultURL?.appendingPathComponent(relativePath)
    }

    func read(_ path: String) throws -> String {
        guard let url = url(for: path) else { throw CocoaError(.fileNoSuchFile) }
        return try String(contentsOf: url, encoding: .utf8)
    }

    func write(_ text: String, to path: String) throws {
        guard let url = url(for: path) else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Crée une note pour l'UE (dans son dossier, sinon `CHPS/<code>`), taguée `#chps/<code>`.
    func createNote(title rawTitle: String, for course: Course) throws -> String {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = course.vaultFolder ?? "CHPS/\(course.code)"
        let safeName = title
            .components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|#^[]"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        var path = "\(folder)/\(safeName.isEmpty ? "Sans titre" : safeName).md"
        var index = 2
        while let url = url(for: path), FileManager.default.fileExists(atPath: url.path) {
            path = "\(folder)/\(safeName) \(index).md"
            index += 1
        }
        let template = """
        ---
        tags: [\(Self.tag(for: course))]
        ue: \(course.code)
        ---
        # \(title.isEmpty ? "Sans titre" : title)


        """
        try write(template, to: path)
        return path
    }

    func obsidianURL(for path: String) -> URL? {
        var components = URLComponents()
        components.scheme = "obsidian"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "vault", value: vaultName),
                                 URLQueryItem(name: "file", value: path)]
        return components.url
    }

    func openInObsidian(_ path: String) {
        guard let url = obsidianURL(for: path) else { return }
        NSWorkspace.shared.open(url)
    }

    func refresh() async { await reindex(changed: []) }
}
