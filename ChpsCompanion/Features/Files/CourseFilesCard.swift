import AppKit
import PDFKit
import QuickLook
import SwiftData
import SwiftUI

/// Fichiers d'une UE : miniatures, catégories, Espace = aperçu QuickLook, double-clic = lecteur PDF.
struct CourseFilesCard: View {
    @Environment(FileLibrary.self) private var library
    @Environment(AppRouter.self) private var router
    let course: Course

    @State private var selection: PersistentIdentifier?
    @State private var previewURL: URL?
    @State private var categoryFilter: FileCategory?
    @FocusState private var isFocused: Bool

    private var sortedFiles: [ImportedFile] {
        course.files
            .filter { categoryFilter == nil || $0.category == categoryFilter }
            .sorted { $0.importedAt > $1.importedAt }
    }

    private var presentCategories: [FileCategory] {
        FileCategory.allCases.filter { category in course.files.contains { $0.category == category } }
    }

    var body: some View {
        let files = sortedFiles
        let urls = files.compactMap { library.url(for: $0) }

        DashboardCard(title: "Fichiers", subtitle: subtitle) {
            Button {
                Task { await library.chooseAndImport(into: course) }
            } label: {
                Label("Importer…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.tactile(.secondary, size: .small))
        } content: {
            if course.files.isEmpty {
                DropHint(course: course)
            } else {
                VStack(alignment: .leading, spacing: DS.Space.md) {
                    if presentCategories.count > 1 {
                        categoryFilterBar
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: DS.Space.sm)],
                              alignment: .leading, spacing: DS.Space.sm) {
                        ForEach(files) { file in
                            FileTile(file: file,
                                     isSelected: selection == file.persistentModelID,
                                     onSelect: {
                                         selection = file.persistentModelID
                                         isFocused = true
                                     },
                                     onOpen: { open(file) },
                                     onPreview: { previewURL = library.url(for: file) })
                        }
                    }
                    Text("Espace : aperçu rapide · double-clic : ouvrir · glisser-déposer pour ajouter")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
                .motion(DS.Motion.panel, value: files.map(\.persistentModelID))
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.space) {
            guard let selected = files.first(where: { $0.persistentModelID == selection }) else { return .ignored }
            previewURL = previewURL == nil ? library.url(for: selected) : nil
            return .handled
        }
        .onKeyPress(.leftArrow) { moveSelection(-1, in: files) }
        .onKeyPress(.rightArrow) { moveSelection(1, in: files) }
        .quickLookPreview($previewURL, in: urls)
    }

    private var subtitle: String {
        let pdfs = course.files.filter { $0.kind == .pdf }.count
        let images = course.files.count - pdfs
        var parts: [String] = []
        if pdfs > 0 { parts.append("\(pdfs) PDF") }
        if images > 0 { parts.append("\(images) image\(images > 1 ? "s" : "")") }
        return parts.isEmpty ? "PDF et images de la matière" : parts.joined(separator: " · ")
    }

    private var categoryFilterBar: some View {
        let options: [FileCategory?] = [nil] + presentCategories.map(Optional.some)
        return PillPicker(options: options, selection: $categoryFilter, size: .small) { option in
            Text(option?.rawValue ?? "Tous")
        }
    }

    private func moveSelection(_ offset: Int, in files: [ImportedFile]) -> KeyPress.Result {
        guard !files.isEmpty else { return .ignored }
        let current = files.firstIndex { $0.persistentModelID == selection } ?? -offset
        let next = min(max(current + offset, 0), files.count - 1)
        selection = files[next].persistentModelID
        if previewURL != nil { previewURL = library.url(for: files[next]) }
        return .handled
    }

    private func open(_ file: ImportedFile) {
        guard let url = library.url(for: file), library.isAvailable(file) else { return }
        if file.kind == .pdf {
            router.pdfViewer = PDFViewerRequest(url: url, title: file.fileName)
        } else {
            previewURL = url
        }
    }
}

// MARK: - Tuile

private struct FileTile: View {
    @Environment(FileLibrary.self) private var library
    let file: ImportedFile
    let isSelected: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onPreview: () -> Void

    @State private var isHovered = false
    @State private var isConfirmingDelete = false

    var body: some View {
        let available = library.isAvailable(file)

        VStack(alignment: .leading, spacing: DS.Space.xs) {
            ZStack(alignment: .topTrailing) {
                ThumbnailView(url: library.url(for: file), kind: file.kind)
                    .frame(height: 96)
                    .frame(maxWidth: .infinity)
                    .background(DS.Palette.surfaceSunken)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.row - 4, style: .continuous))
                    .opacity(available ? 1 : 0.4)

                if isHovered && available {
                    actionsMenu
                        .padding(DS.Space.xxs)
                        .transition(.opacity)
                }
                if !available {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DS.Palette.accent)
                        .padding(DS.Space.xs)
                        .help("Fichier introuvable (Vault déconnecté ou fichier déplacé)")
                }
            }
            Text(file.fileName)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.ink)
                .lineLimit(2, reservesSpace: true)
                .truncationMode(.middle)
            HStack(spacing: DS.Space.xxs) {
                Text(file.category.rawValue)
                Text("·")
                Text(meta)
                    .monospacedDigit()
            }
            .font(DS.Typography.caption)
            .foregroundStyle(DS.Palette.inkTertiary)
            .lineLimit(1)
        }
        .padding(DS.Space.xs)
        .background(isSelected ? DS.Palette.surfaceRaised : (isHovered ? DS.Palette.hoverFill : .clear),
                    in: RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                .strokeBorder(isSelected ? DS.Palette.ink : .clear, lineWidth: 1.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous))
        .onTapGesture(count: 2, perform: onOpen)
        .onTapGesture(count: 1, perform: onSelect)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
        .motion(DS.Motion.micro, value: isSelected)
        .contextMenu { menuItems }
        .draggable(library.url(for: file) ?? URL(fileURLWithPath: "/")) // glisser vers le Finder, Obsidian…
        .help(file.relativePath)
        .confirmationDialog("Placer « \(file.fileName) » dans la corbeille ?", isPresented: $isConfirmingDelete) {
            Button("Mettre à la corbeille", role: .destructive) { library.moveToTrash(file) }
        }
    }

    private var meta: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(file.byteSize), countStyle: .file)
        if let pages = file.pageCount { return "\(pages) p. · \(size)" }
        return size
    }

    private var actionsMenu: some View {
        Menu {
            menuItems
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(IconButtonStyle(diameter: 24))
        .fixedSize()
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("Aperçu rapide", action: onPreview)
        Button("Ouvrir", action: onOpen)
        Button("Afficher dans le Finder") { library.revealInFinder(file) }
        Menu("Catégorie") {
            ForEach(FileCategory.allCases) { category in
                Button {
                    file.category = category
                } label: {
                    if category == file.category { Label(category.rawValue, systemImage: "checkmark") } else { Text(category.rawValue) }
                }
            }
        }
        Divider()
        Button("Mettre à la corbeille", role: .destructive) { isConfirmingDelete = true }
    }
}

struct ThumbnailView: View {
    let url: URL?
    let kind: FileKind

    @State private var image: CGImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .aspectRatio(contentMode: kind == .image ? .fill : .fit)
                    .padding(kind == .pdf ? DS.Space.xs : 0)
                    .transition(.opacity)
            } else {
                Image(systemName: kind == .pdf ? "doc.richtext" : "photo")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .task(id: url) {
            guard let url else { return }
            let generated = await ThumbnailCache.shared.thumbnail(for: url, size: CGSize(width: 240, height: 192),
                                                                  scale: displayScale)
            withAnimation(DS.Motion.micro) { image = generated }
        }
    }
}

/// Zone d'appel au dépôt quand l'UE n'a encore aucun fichier.
private struct DropHint: View {
    @Environment(VaultService.self) private var vault
    let course: Course

    var body: some View {
        VStack(spacing: DS.Space.xs) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(DS.Palette.inkTertiary)
            Text("Dépose ici des PDF ou des images")
                .font(DS.Typography.bodyEmphasis)
                .foregroundStyle(DS.Palette.inkSecondary)
            Text(vault.isConnected
                 ? "Rangés dans \(vault.attachmentsFolder)/\(course.code) — visibles dans Obsidian"
                 : "Rangés dans l'app · connecte un Vault pour les retrouver dans Obsidian")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.inkTertiary)
        }
        .frame(maxWidth: .infinity, minHeight: 136)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                .strokeBorder(DS.Palette.strokeStrong, style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
        )
    }
}

// MARK: - Zone de dépôt (toute la fiche matière)

struct FileDropZone: ViewModifier {
    @Environment(FileLibrary.self) private var library
    @Environment(VaultService.self) private var vault
    let course: Course

    @State private var isTargeted = false
    @State private var dashPhase: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                let accepted = urls.filter(FileLibrary.isAccepted)
                guard !accepted.isEmpty else { return false }
                Task { await library.importFiles(urls, into: course) }
                return true
            } isTargeted: { targeted in
                isTargeted = targeted
            }
            .overlay {
                if isTargeted {
                    ZStack {
                        RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous)
                            .fill(course.tint.color.opacity(0.08))
                        RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous)
                            .strokeBorder(course.tint.color,
                                          style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [8, 6], dashPhase: dashPhase))
                        VStack(spacing: DS.Space.xs) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(course.tint.color)
                                .symbolEffect(.bounce, value: isTargeted)
                            Text("Déposer dans \(course.code)")
                                .font(DS.Typography.title)
                                .foregroundStyle(DS.Palette.ink)
                            Text(vault.isConnected ? "\(vault.attachmentsFolder)/\(course.code)" : "PDF et images")
                                .font(DS.Typography.code)
                                .foregroundStyle(DS.Palette.inkSecondary)
                        }
                        .padding(DS.Space.xl)
                        .cardSurface(fill: DS.Palette.surfaceRaised)
                        .floatingShadow()
                    }
                    .padding(DS.Space.md)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.99)))
                    .onAppear {
                        dashPhase = 0
                        withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) { dashPhase = -28 }
                    }
                }
            }
            .motion(DS.Motion.panel, value: isTargeted)
    }
}

extension View {
    func fileDropZone(for course: Course) -> some View {
        modifier(FileDropZone(course: course))
    }
}

// MARK: - Lecteur PDF

struct PDFViewerRequest: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
}

struct PDFViewerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: PDFViewerRequest

    @State private var pageCount = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.md) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(request.title)
                        .font(DS.Typography.cardTitle)
                        .foregroundStyle(DS.Palette.ink)
                        .lineLimit(1)
                    Text("\(pageCount) page\(pageCount > 1 ? "s" : "")")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
                Spacer()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([request.url])
                } label: {
                    Label("Finder", systemImage: "folder")
                }
                .buttonStyle(.tactile(.secondary, size: .small))
                Button {
                    NSWorkspace.shared.open(request.url)
                } label: {
                    Label("Ouvrir dans Aperçu", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.tactile(.secondary, size: .small))
                Button("Fermer") { dismiss() }
                    .buttonStyle(.tactile(.primary, size: .small))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, DS.Space.lg)
            .padding(.vertical, DS.Space.sm)
            Divider().overlay(DS.Palette.hairline)
            PDFKitView(url: request.url, pageCount: $pageCount)
        }
        .frame(minWidth: 820, idealWidth: 960, minHeight: 640, idealHeight: 820)
        .background(DS.Palette.surface)
    }
}

struct PDFKitView: NSViewRepresentable {
    let url: URL
    @Binding var pageCount: Int

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = NSColor(DS.Palette.canvas)
        load(into: view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { load(into: view) }
    }

    private func load(into view: PDFView) {
        let document = PDFDocument(url: url)
        view.document = document
        let count = document?.pageCount ?? 0
        DispatchQueue.main.async { pageCount = count }
    }
}
