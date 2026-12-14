import AppKit
import Foundation
import Observation
import PDFKit
import QuickLookThumbnailing
import SwiftData
import UniformTypeIdentifiers

/// Copie, classement et suivi des PDF / images par UE.
///
/// Rangement : `<Vault>/<attachements>/<CODE-UE>/` si un Vault est connecté (visible dans Obsidian),
/// sinon `Application Support/…/Fichiers/<CODE-UE>/`.
@MainActor
@Observable
final class FileLibrary {
    private(set) var lastImportMessage: String?

    private let context: ModelContext
    private let vault: VaultService
    private let operations = FileOperations()

    static let acceptedTypes: [UTType] = [.pdf, .image]

    init(context: ModelContext, vault: VaultService) {
        self.context = context
        self.vault = vault
    }

    // MARK: Emplacements

    var localRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Fichiers", isDirectory: true)
    }

    private func root(for storage: FileStorage) -> URL? {
        switch storage {
        case .vault: vault.vaultURL
        case .local: localRoot
        }
    }

    /// Dossier de rangement d'une UE, relatif à la racine du stockage.
    private func folder(for course: Course, storage: FileStorage) -> String {
        switch storage {
        case .vault: "\(vault.attachmentsFolder)/\(course.code)"
        case .local: course.code
        }
    }

    func url(for file: ImportedFile) -> URL? {
        root(for: file.storage)?.appendingPathComponent(file.relativePath)
    }

    func isAvailable(_ file: ImportedFile) -> Bool {
        guard let url = url(for: file) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: Import

    static func isAccepted(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return acceptedTypes.contains { type.conforms(to: $0) }
    }

    @discardableResult
    func importFiles(_ urls: [URL], into course: Course) async -> Int {
        let accepted = urls.filter(Self.isAccepted)
        let rejected = urls.count - accepted.count
        let storage: FileStorage = vault.isConnected ? .vault : .local
        guard let root = root(for: storage) else { return 0 }
        let folder = folder(for: course, storage: storage)
        let destination = root.appendingPathComponent(folder, isDirectory: true)

        var imported = 0
        var failures: [String] = []
        for source in accepted {
            do {
                let result = try await operations.copy(source, into: destination)
                let kind: FileKind = result.isPDF ? .pdf : .image
                let file = ImportedFile(fileName: result.url.lastPathComponent,
                                        relativePath: "\(folder)/\(result.url.lastPathComponent)",
                                        storage: storage, kind: kind,
                                        category: .guess(fileName: result.url.lastPathComponent, kind: kind),
                                        byteSize: result.byteSize, pageCount: result.pageCount)
                context.insert(file)
                file.course = course
                imported += 1
            } catch {
                failures.append("\(source.lastPathComponent) : \(error.localizedDescription)")
            }
        }
        try? context.save()

        var parts: [String] = []
        if imported > 0 { parts.append("\(imported) fichier\(imported > 1 ? "s" : "") importé\(imported > 1 ? "s" : "") dans \(course.code)") }
        if rejected > 0 { parts.append("\(rejected) ignoré\(rejected > 1 ? "s" : "") (PDF et images uniquement)") }
        parts += failures
        lastImportMessage = parts.isEmpty ? nil : parts.joined(separator: " · ")
        return imported
    }

    func chooseAndImport(into course: Course) async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.acceptedTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Importer"
        panel.message = "PDF (cours, sujets, articles) et images (schémas, courbes) pour \(course.code)"
        guard panel.runModal() == .OK else { return }
        await importFiles(panel.urls, into: course)
    }

    // MARK: Actions

    func moveToTrash(_ file: ImportedFile) {
        if let url = url(for: file) {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        context.delete(file)
        try? context.save()
    }

    func revealInFinder(_ file: ImportedFile) {
        guard let url = url(for: file) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func clearMessage() { lastImportMessage = nil }

    /// Message affiché dans le bandeau de confirmation (téléchargements Moodle…).
    func announce(_ message: String) { lastImportMessage = message }

    // MARK: Rapprochement avec le disque

    /// Synchronise la base avec les dossiers d'attachements du Vault :
    /// un PDF / une image ajouté depuis Obsidian ou le Finder apparaît dans la fiche UE,
    /// une entrée dont le fichier a disparu est retirée.
    func reconcile() async {
        guard let vaultRoot = vault.vaultURL else { return }
        let courses = (try? context.fetch(FetchDescriptor<Course>())) ?? []
        var changed = false

        for course in courses {
            let folder = folder(for: course, storage: .vault)
            let directory = vaultRoot.appendingPathComponent(folder, isDirectory: true)
            let onDisk = await operations.listAccepted(in: directory)
            let known = Set(course.files.filter { $0.storage == .vault }.map(\.relativePath))

            for entry in onDisk where !known.contains("\(folder)/\(entry.name)") {
                let kind: FileKind = entry.isPDF ? .pdf : .image
                let file = ImportedFile(fileName: entry.name, relativePath: "\(folder)/\(entry.name)",
                                        storage: .vault, kind: kind,
                                        category: .guess(fileName: entry.name, kind: kind),
                                        byteSize: entry.byteSize, pageCount: entry.pageCount)
                context.insert(file)
                file.course = course
                changed = true
            }

            let present = Set(onDisk.map { "\(folder)/\($0.name)" })
            for file in course.files where file.storage == .vault && file.relativePath.hasPrefix(folder + "/")
                && !present.contains(file.relativePath) {
                context.delete(file)
                changed = true
            }
        }
        if changed { try? context.save() }
    }
}

// MARK: - Opérations disque (hors thread principal)

actor FileOperations {
    struct CopyResult: Sendable {
        let url: URL
        let byteSize: Int
        let pageCount: Int?
        let isPDF: Bool
    }

    struct Entry: Sendable {
        let name: String
        let byteSize: Int
        let pageCount: Int?
        let isPDF: Bool
    }

    func copy(_ source: URL, into directory: URL) throws -> CopyResult {
        let didAccess = source.startAccessingSecurityScopedResource()
        defer { if didAccess { source.stopAccessingSecurityScopedResource() } }

        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = uniqueURL(for: source.lastPathComponent, in: directory)
        try manager.copyItem(at: source, to: destination)
        return describe(destination)
    }

    func listAccepted(in directory: URL) -> [Entry] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        return urls.filter { FileLibraryTypes.isAccepted($0) }.map { url in
            let described = describe(url)
            return Entry(name: url.lastPathComponent, byteSize: described.byteSize,
                         pageCount: described.pageCount, isPDF: described.isPDF)
        }
    }

    private func describe(_ url: URL) -> CopyResult {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let isPDF = url.pathExtension.lowercased() == "pdf"
        let pages = isPDF ? PDFDocument(url: url)?.pageCount : nil
        return CopyResult(url: url, byteSize: size, pageCount: pages, isPDF: isPDF)
    }

    /// `sujet.pdf` → `sujet 2.pdf` si le nom est déjà pris.
    private func uniqueURL(for name: String, in directory: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = directory.appendingPathComponent(name)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent(ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)")
            index += 1
        }
        return candidate
    }
}

/// Filtre de types utilisable hors du MainActor.
enum FileLibraryTypes {
    static func isAccepted(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .pdf) || type.conforms(to: .image)
    }
}

// MARK: - Miniatures

actor ThumbnailCache {
    static let shared = ThumbnailCache()

    private var images: [String: CGImage] = [:]

    func thumbnail(for url: URL, size: CGSize, scale: CGFloat) async -> CGImage? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let key = "\(url.path)|\(Int(size.width))|\(modified.timeIntervalSince1970)"
        if let cached = images[key] { return cached }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: scale, representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else {
            return nil
        }
        let image = representation.cgImage
        images[key] = image
        return image
    }
}
