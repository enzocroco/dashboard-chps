import AppKit
import QuickLook
import SwiftData
import SwiftUI

/// Bibliothèque : vue globale des fichiers de cours et des notes Obsidian, rangés par semestre puis par UE.
struct LibraryView: View {
    @Environment(AppRouter.self) private var router
    @Environment(FileLibrary.self) private var library
    @Environment(VaultService.self) private var vault
    @Query(sort: \Course.code) private var courses: [Course]
    @Query(sort: \ImportedFile.importedAt, order: .reverse) private var allFiles: [ImportedFile]

    @State private var query = ""
    @State private var categoryFilter: FileCategory?
    @State private var fileSort: LibrarySort = .recent
    @State private var noteSort: LibrarySort = .recent
    @State private var collapsed: Set<String> = []
    @State private var selection: PersistentIdentifier?
    @State private var previewURL: URL?
    @FocusState private var isListFocused: Bool

    private var mode: LibraryMode { router.libraryMode }
    private var scope: LibraryScope { router.libraryScope }

    // MARK: Données

    /// UE triées par semestre puis par code.
    private var orderedCourses: [Course] {
        courses.sorted { lhs, rhs in
            let left = SemesterCode.allCases.firstIndex(of: lhs.semester) ?? 0
            let right = SemesterCode.allCases.firstIndex(of: rhs.semester) ?? 0
            return left == right ? lhs.code.localizedStandardCompare(rhs.code) == .orderedAscending : left < right
        }
    }

    private var coursesInScope: [Course] {
        switch scope {
        case .all: orderedCourses
        case .semester(let semester): orderedCourses.filter { $0.semester == semester }
        case .course(let code): orderedCourses.filter { $0.code == code }
        case .unsorted: []
        }
    }

    private var scopedCourse: Course? {
        if case .course(let code) = scope { return courses.first { $0.code == code } }
        return nil
    }

    private var needle: String {
        query.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: DS.locale)
    }

    private func matches(_ text: String) -> Bool {
        needle.isEmpty || text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: DS.locale).contains(needle)
    }

    private func fileMatches(_ file: ImportedFile) -> Bool {
        (categoryFilter == nil || file.category == categoryFilter)
            && matches("\(file.fileName) \(file.course?.code ?? "") \(file.category.rawValue)")
    }

    private func sorted(_ files: [ImportedFile]) -> [ImportedFile] {
        switch fileSort {
        case .recent: files.sorted { $0.importedAt > $1.importedAt }
        case .name: files.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
        case .size: files.sorted { $0.byteSize > $1.byteSize }
        }
    }

    private var fileGroups: [LibraryGroup<ImportedFile>] {
        var groups = coursesInScope.map { course in
            LibraryGroup(id: course.code, course: course, items: sorted(course.files.filter(fileMatches)))
        }
        if scope == .all || scope == .unsorted {
            let orphans = allFiles.filter { $0.course == nil && fileMatches($0) }
            groups.append(LibraryGroup(id: LibraryGroup<ImportedFile>.unsortedID, course: nil, items: sorted(orphans)))
        }
        return groups.filter { !$0.items.isEmpty }
    }

    private func noteMatches(_ note: VaultNote) -> Bool {
        matches("\(note.title) \(note.path) \(note.excerpt) \(note.tags.joined(separator: " "))")
    }

    private func sorted(_ notes: [VaultNote], indexPath: String?) -> [VaultNote] {
        notes.sorted { lhs, rhs in
            if lhs.path == indexPath { return true }
            if rhs.path == indexPath { return false }
            switch noteSort {
            case .name: return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            case .recent, .size: return lhs.modified > rhs.modified
            }
        }
    }

    /// Notes de chaque UE, calculées une seule fois par rendu.
    private var notesByCourse: [String: [VaultNote]] {
        Dictionary(uniqueKeysWithValues: courses.map { ($0.code, vault.notes(for: $0)) })
    }

    private func unsortedNotes(_ byCourse: [String: [VaultNote]]) -> [VaultNote] {
        let linked = Set(byCourse.values.flatMap { $0.map(\.path) })
        return vault.notes.filter { !linked.contains($0.path) }
    }

    private func noteGroups(_ byCourse: [String: [VaultNote]]) -> [LibraryGroup<VaultNote>] {
        var groups = coursesInScope.map { course in
            LibraryGroup(id: course.code, course: course,
                         items: sorted((byCourse[course.code] ?? []).filter(noteMatches), indexPath: course.vaultIndexNote))
        }
        if scope == .all || scope == .unsorted {
            groups.append(LibraryGroup(id: LibraryGroup<VaultNote>.unsortedID, course: nil,
                                       items: sorted(unsortedNotes(byCourse).filter(noteMatches), indexPath: nil)))
        }
        return groups.filter { !$0.items.isEmpty }
    }

    // MARK: Vue

    var body: some View {
        let byCourse = notesByCourse
        let groups = fileGroups
        let visibleFiles = groups.filter { !collapsed.contains($0.id) }.flatMap(\.items)

        HStack(alignment: .top, spacing: DS.Space.xl) {
            LibraryScopeColumn(courses: orderedCourses, counts: counts(byCourse))
                .frame(width: 240)

            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xl) {
                    header(byCourse)
                    toolbar
                    switch mode {
                    case .files: filesContent(groups)
                    case .notes: notesContent(noteGroups(byCourse))
                    }
                }
                .padding(.vertical, DS.Space.xxl)
                .padding(.trailing, DS.Space.xxl)
                .frame(maxWidth: 1080, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isListFocused)
            .onKeyPress(.space) {
                guard mode == .files, let file = visibleFiles.first(where: { $0.persistentModelID == selection }) else {
                    return .ignored
                }
                previewURL = previewURL == nil ? library.url(for: file) : nil
                return .handled
            }
            .onKeyPress(.upArrow) { moveSelection(-1, in: visibleFiles) }
            .onKeyPress(.downArrow) { moveSelection(1, in: visibleFiles) }
            .onKeyPress(.return) {
                guard mode == .files, let file = visibleFiles.first(where: { $0.persistentModelID == selection }) else {
                    return .ignored
                }
                open(file)
                return .handled
            }
            .quickLookPreview($previewURL, in: visibleFiles.compactMap { library.url(for: $0) })
        }
        .padding(.leading, DS.Space.xxl)
        .padding(.top, DS.Space.xxl)
        .modifier(OptionalFileDropZone(course: mode == .files ? scopedCourse : nil))
        .overlay(alignment: .bottom) {
            if let message = library.lastImportMessage {
                ImportToast(message: message) { library.clearMessage() }
                    .padding(.bottom, DS.Space.xl)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .motion(DS.Motion.panel, value: library.lastImportMessage)
        .motion(DS.Motion.panel, value: mode)
        .onChange(of: mode) {
            categoryFilter = nil
            selection = nil
            previewURL = nil
        }
        .onChange(of: scope) { selection = nil }
    }

    private func counts(_ byCourse: [String: [VaultNote]]) -> LibraryCounts {
        switch mode {
        case .files:
            return LibraryCounts(
                all: allFiles.count,
                perCourse: Dictionary(uniqueKeysWithValues: courses.map { ($0.code, $0.files.count) }),
                unsorted: allFiles.filter { $0.course == nil }.count
            )
        case .notes:
            return LibraryCounts(
                all: vault.notes.count,
                perCourse: byCourse.mapValues(\.count),
                unsorted: unsortedNotes(byCourse).count
            )
        }
    }

    // MARK: En-tête

    private func header(_ byCourse: [String: [VaultNote]]) -> some View {
        @Bindable var router = router
        return HStack(alignment: .center, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(scopeTitle)
                    .font(DS.Typography.pageTitle)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                Text(summary)
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: DS.Space.md)
            PillPicker(options: LibraryMode.allCases, selection: $router.libraryMode) { option in
                Label(option.rawValue, systemImage: option.symbol)
                    .labelStyle(TightLabelStyle())
            }
            if mode == .files, let course = scopedCourse {
                Button {
                    Task { await library.chooseAndImport(into: course) }
                } label: {
                    Label("Importer…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.tactile(.primary))
            } else if mode == .notes, vault.isConnected, let course = scopedCourse {
                Button {
                    createNote(for: course)
                } label: {
                    Label("Nouvelle note", systemImage: "plus")
                }
                .buttonStyle(.tactile(.primary))
            }
        }
    }

    private var scopeTitle: String {
        switch scope {
        case .all: "Bibliothèque"
        case .semester(let semester): "\(semester.level) · \(semester.rawValue)"
        case .course(let code): courses.first { $0.code == code }?.title ?? code
        case .unsorted: mode == .files ? "Fichiers hors UE" : "Notes hors UE"
        }
    }

    private var summary: String {
        let scoped = scope == .all ? courses : coursesInScope
        switch mode {
        case .files:
            let files = scope == .unsorted ? allFiles.filter { $0.course == nil } : scoped.flatMap(\.files)
            let pdfs = files.filter { $0.kind == .pdf }.count
            let images = files.filter { $0.kind == .image }.count
            let size = ByteCountFormatter.string(fromByteCount: Int64(files.reduce(0) { $0 + $1.byteSize }), countStyle: .file)
            var parts = ["\(pdfs) PDF", "\(images) image\(images > 1 ? "s" : "")", size]
            if case .course(let code) = scope { parts.insert(code, at: 0) }
            return parts.joined(separator: " · ")
        case .notes:
            guard vault.isConnected else { return "Vault Obsidian non connecté" }
            let count: Int = switch scope {
            case .all: vault.notes.count
            case .unsorted: unsortedNotes(notesByCourse).count
            default: Set(scoped.flatMap { vault.notes(for: $0).map(\.path) }).count
            }
            return "\(count) note\(count > 1 ? "s" : "") · Vault \(vault.vaultName)"
        }
    }

    // MARK: Barre d'outils

    private var toolbar: some View {
        HStack(spacing: DS.Space.sm) {
            LibrarySearchField(text: $query, prompt: mode == .files ? "Filtrer les fichiers" : "Filtrer les notes, #tags")
            if mode == .files {
                let options: [FileCategory?] = [nil] + FileCategory.allCases.map(Optional.some)
                PillPicker(options: options, selection: $categoryFilter, size: .small) { option in
                    Text(option?.rawValue ?? "Tous")
                }
            }
            Spacer(minLength: DS.Space.xs)
            sortMenu
        }
    }

    private var sortMenu: some View {
        let options: [LibrarySort] = mode == .files ? LibrarySort.allCases : [.recent, .name]
        let current = mode == .files ? fileSort : noteSort
        return Menu {
            ForEach(options) { option in
                Button {
                    if mode == .files { fileSort = option } else { noteSort = option }
                } label: {
                    if option == current { Label(option.rawValue, systemImage: "checkmark") } else { Text(option.rawValue) }
                }
            }
        } label: {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "arrow.up.arrow.down")
                Text(current.rawValue)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.tactile(.secondary, size: .small))
        .fixedSize()
        .help("Trier")
    }

    // MARK: Fichiers

    @ViewBuilder
    private func filesContent(_ groups: [LibraryGroup<ImportedFile>]) -> some View {
        if groups.isEmpty {
            filesEmptyState
        } else {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                FileColumnsHeader()
                ForEach(groups) { group in
                    LibraryGroupSection(group: group, collapsed: $collapsed, showsHeader: scopedCourse == nil) {
                        ForEach(group.items) { file in
                            LibraryFileRow(file: file,
                                           showsCourse: false,
                                           isSelected: selection == file.persistentModelID,
                                           onSelect: {
                                               selection = file.persistentModelID
                                               isListFocused = true
                                           },
                                           onOpen: { open(file) },
                                           onPreview: { previewURL = library.url(for: file) })
                        }
                    }
                }
                Text("↑↓ : parcourir · Espace : aperçu rapide · ↵ ou double-clic : ouvrir · glisser une ligne vers le Finder ou Obsidian")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
            .motion(DS.Motion.panel, value: groups.map(\.id))
            .motion(DS.Motion.panel, value: collapsed)
        }
    }

    @ViewBuilder
    private var filesEmptyState: some View {
        let filtering = !needle.isEmpty || categoryFilter != nil
        LibraryEmptyState(
            symbol: filtering ? "line.3.horizontal.decrease" : "doc.on.doc",
            title: filtering ? "Aucun fichier ne correspond" : (scopedCourse == nil ? "Aucun fichier de cours" : "Aucun fichier dans cette UE"),
            message: filtering
                ? "Change la recherche ou la catégorie pour élargir le filtre."
                : (scopedCourse == nil
                   ? "Choisis une UE à gauche puis importe tes PDF et images, ou glisse-les sur sa fiche : ils sont rangés automatiquement par matière."
                   : "Glisse des PDF ou des images ici, ou utilise Importer. Ils seront rangés dans le dossier de l'UE.")
        ) {
            if filtering {
                Button("Effacer les filtres") {
                    query = ""
                    categoryFilter = nil
                }
                .buttonStyle(.tactile(.secondary))
            } else if let course = scopedCourse {
                Button {
                    Task { await library.chooseAndImport(into: course) }
                } label: {
                    Label("Importer des fichiers…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.tactile(.primary))
            }
        }
    }

    private func moveSelection(_ offset: Int, in files: [ImportedFile]) -> KeyPress.Result {
        guard mode == .files, !files.isEmpty else { return .ignored }
        let current = files.firstIndex { $0.persistentModelID == selection } ?? (offset > 0 ? -1 : files.count)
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

    // MARK: Notes

    @ViewBuilder
    private func notesContent(_ groups: [LibraryGroup<VaultNote>]) -> some View {
        if !vault.isConnected {
            LibraryEmptyState(symbol: "books.vertical",
                              title: "Connecte ton Vault Obsidian",
                              message: "Tes notes de cours seront rangées ici par UE : dossier associé, note index et tag #chps/<code>.") {
                SettingsLink { Text("Connecter le Vault…") }
                    .buttonStyle(.tactile(.primary))
            }
        } else if groups.isEmpty {
            LibraryEmptyState(symbol: needle.isEmpty ? "doc.text" : "line.3.horizontal.decrease",
                              title: needle.isEmpty ? "Aucune note ici" : "Aucune note ne correspond",
                              message: needle.isEmpty
                                ? "Associe un dossier du Vault à l'UE depuis sa fiche, ou tague tes notes #chps/<code>."
                                : "Change la recherche pour élargir le filtre.") {
                if let course = scopedCourse, needle.isEmpty {
                    Button {
                        createNote(for: course)
                    } label: {
                        Label("Nouvelle note", systemImage: "plus")
                    }
                    .buttonStyle(.tactile(.primary))
                } else if !needle.isEmpty {
                    Button("Effacer la recherche") { query = "" }
                        .buttonStyle(.tactile(.secondary))
                }
            }
        } else {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                ForEach(groups) { group in
                    LibraryGroupSection(group: group, collapsed: $collapsed, showsHeader: scopedCourse == nil,
                                        startsCollapsed: group.course == nil && scope == .all) {
                        ForEach(group.items) { note in
                            LibraryNoteRow(note: note, isIndex: note.path == group.course?.vaultIndexNote)
                        }
                    }
                }
            }
            .motion(DS.Motion.panel, value: groups.map(\.id))
            .motion(DS.Motion.panel, value: collapsed)
        }
    }

    private func createNote(for course: Course) {
        guard let path = try? vault.createNote(title: "Nouvelle note", for: course) else { return }
        router.openNote(path, startEditing: true)
        Task { await vault.refresh() }
    }
}

// MARK: - Types

enum LibraryMode: String, CaseIterable, Hashable, Sendable {
    case files = "Fichiers", notes = "Notes"

    var symbol: String {
        switch self {
        case .files: "doc.on.doc"
        case .notes: "doc.text"
        }
    }
}

enum LibraryScope: Hashable, Sendable {
    case all
    case semester(SemesterCode)
    case course(String)
    case unsorted
}

enum LibrarySort: String, CaseIterable, Identifiable, Hashable {
    case recent = "Récents", name = "Nom", size = "Taille"
    var id: String { rawValue }
}

struct LibraryCounts {
    let all: Int
    let perCourse: [String: Int]
    let unsorted: Int

    func semester(_ semester: SemesterCode, courses: [Course]) -> Int {
        courses.filter { $0.semester == semester }.reduce(0) { $0 + (perCourse[$1.code] ?? 0) }
    }
}

struct LibraryGroup<Item>: Identifiable {
    static var unsortedID: String { "__unsorted" }
    let id: String
    let course: Course?
    let items: [Item]
}

// MARK: - Colonne de classement

private struct LibraryScopeColumn: View {
    @Environment(AppRouter.self) private var router
    let courses: [Course]
    let counts: LibraryCounts

    @Namespace private var selection

    private var semesters: [SemesterCode] {
        SemesterCode.allCases.filter { semester in courses.contains { $0.semester == semester } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.md) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    ScopeRow(scope: .all, symbol: "tray.2", title: "Tout", count: counts.all, namespace: selection)
                    if counts.unsorted > 0 {
                        ScopeRow(scope: .unsorted, symbol: "questionmark.folder", title: "Hors UE",
                                 count: counts.unsorted, namespace: selection)
                    }
                }

                ForEach(semesters) { semester in
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        ScopeRow(scope: .semester(semester), symbol: "folder",
                                 title: "\(semester.level) · \(semester.rawValue)",
                                 count: counts.semester(semester, courses: courses), namespace: selection)
                        ForEach(courses.filter { $0.semester == semester }) { course in
                            ScopeRow(scope: .course(course.code), course: course,
                                     count: counts.perCourse[course.code] ?? 0, namespace: selection)
                        }
                    }
                }
            }
            .padding(DS.Space.xs)
            .motion(DS.Motion.micro, value: router.libraryScope)
        }
        .scrollIndicators(.never)
        .frame(maxHeight: .infinity, alignment: .top)
        .cardSurface()
        .padding(.bottom, DS.Space.xxl)
    }
}

private struct ScopeRow: View {
    @Environment(AppRouter.self) private var router
    let scope: LibraryScope
    var symbol: String?
    var title: String?
    var course: Course?
    let count: Int
    let namespace: Namespace.ID

    @State private var isHovered = false

    init(scope: LibraryScope, symbol: String, title: String, count: Int, namespace: Namespace.ID) {
        self.scope = scope
        self.symbol = symbol
        self.title = title
        self.count = count
        self.namespace = namespace
    }

    init(scope: LibraryScope, course: Course, count: Int, namespace: Namespace.ID) {
        self.scope = scope
        self.course = course
        self.count = count
        self.namespace = namespace
    }

    private var isSelected: Bool { router.libraryScope == scope }

    var body: some View {
        Button {
            router.libraryScope = scope
        } label: {
            HStack(spacing: DS.Space.sm) {
                if let course {
                    Circle()
                        .fill(course.tint.color)
                        .frame(width: 8, height: 8)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(course.code)
                            .font(DS.Typography.codeSmall)
                            .foregroundStyle(DS.Palette.inkTertiary)
                        Text(course.title)
                            .font(isSelected ? DS.Typography.bodyEmphasis : DS.Typography.body)
                            .lineLimit(1)
                    }
                } else {
                    Image(systemName: symbol ?? "folder")
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 13))
                        .frame(width: 18)
                    Text(title ?? "")
                        .font(DS.Typography.bodyEmphasis)
                        .lineLimit(1)
                }
                Spacer(minLength: DS.Space.xs)
                if count > 0 {
                    Text(count, format: .number)
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .contentTransition(.numericText())
                }
            }
            .foregroundStyle(isSelected || isHovered ? DS.Palette.ink : DS.Palette.inkSecondary)
            .padding(.leading, course == nil ? DS.Space.sm : DS.Space.md)
            .padding(.trailing, DS.Space.sm)
            .frame(height: course == nil ? 32 : 40)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                        .fill(DS.Palette.surfaceRaised)
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                                .strokeBorder(DS.Palette.hairline, lineWidth: DS.Stroke.hairline)
                        )
                        .matchedGeometryEffect(id: "library-scope", in: namespace)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                        .fill(DS.Palette.hoverFill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
        .help(course.map { "\($0.code) — \($0.title)" } ?? title ?? "")
    }
}

// MARK: - Groupe repliable

private struct LibraryGroupSection<Item, Rows: View>: View {
    @Environment(AppRouter.self) private var router
    let group: LibraryGroup<Item>
    @Binding var collapsed: Set<String>
    var showsHeader = true
    var startsCollapsed = false
    @ViewBuilder let rows: Rows

    @State private var isHovered = false

    /// Les groupes « repliés par défaut » sont stockés inversés : présents = dépliés.
    private var key: String { startsCollapsed ? "open:\(group.id)" : group.id }
    private var isExpanded: Bool { startsCollapsed ? collapsed.contains(key) : !collapsed.contains(key) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            if showsHeader { header }
            if isExpanded || !showsHeader {
                LazyVStack(spacing: DS.Space.xxs) { rows }
                    .padding(DS.Space.xs)
                    .cardSurface()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var header: some View {
        HStack(spacing: DS.Space.xs) {
            Button {
                if collapsed.contains(key) { collapsed.remove(key) } else { collapsed.insert(key) }
            } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .frame(width: 16)
                    if let course = group.course {
                        CourseCodeLabel(code: course.code, tint: course.tint)
                        Text(course.title)
                            .font(DS.Typography.cardTitle)
                            .foregroundStyle(DS.Palette.ink)
                            .lineLimit(1)
                    } else {
                        Text("Hors UE")
                            .font(DS.Typography.cardTitle)
                            .foregroundStyle(DS.Palette.ink)
                    }
                    CountBadge(count: group.items.count)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: DS.Space.xs)

            if isHovered, let course = group.course {
                Button {
                    router.libraryScope = .course(course.code)
                } label: {
                    Label("Isoler", systemImage: "scope")
                }
                .buttonStyle(.tactile(.ghost, size: .small))
                .transition(.opacity)
                Button {
                    router.open(courseCode: course.code, semester: course.semester)
                } label: {
                    Label("Fiche UE", systemImage: "arrow.up.right")
                }
                .buttonStyle(.tactile(.ghost, size: .small))
                .transition(.opacity)
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 28)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
    }
}

// MARK: - Ligne fichier

private enum FileColumns {
    static let category: CGFloat = 88
    static let pages: CGFloat = 48
    static let size: CGFloat = 72
    static let date: CGFloat = 96
    static let actions: CGFloat = 88
}

private struct FileColumnsHeader: View {
    var body: some View {
        HStack(spacing: DS.Space.sm) {
            Text("Nom").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 40)
            Text("Catégorie").frame(width: FileColumns.category, alignment: .leading)
            Text("Pages").frame(width: FileColumns.pages, alignment: .trailing)
            Text("Taille").frame(width: FileColumns.size, alignment: .trailing)
            Text("Ajouté").frame(width: FileColumns.date, alignment: .trailing)
            Color.clear.frame(width: FileColumns.actions, height: 1)
        }
        .font(DS.Typography.caption)
        .foregroundStyle(DS.Palette.inkTertiary)
        .padding(.horizontal, DS.Space.md)
    }
}

private struct LibraryFileRow: View {
    @Environment(FileLibrary.self) private var library
    let file: ImportedFile
    let showsCourse: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onPreview: () -> Void

    @State private var isHovered = false
    @State private var isConfirmingDelete = false

    var body: some View {
        let available = library.isAvailable(file)

        HStack(spacing: DS.Space.sm) {
            ThumbnailView(url: library.url(for: file), kind: file.kind)
                .frame(width: 28, height: 28)
                .background(DS.Palette.surfaceSunken)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
                .opacity(available ? 1 : 0.4)

            HStack(spacing: DS.Space.xs) {
                Text(file.fileName)
                    .font(DS.Typography.bodyEmphasis)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !available {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.Palette.accent)
                        .help("Fichier introuvable (Vault déconnecté ou fichier déplacé)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Tag(text: file.category.rawValue)
                .frame(width: FileColumns.category, alignment: .leading)
            Text(file.pageCount.map { "\($0)" } ?? "—")
                .frame(width: FileColumns.pages, alignment: .trailing)
            Text(ByteCountFormatter.string(fromByteCount: Int64(file.byteSize), countStyle: .file))
                .frame(width: FileColumns.size, alignment: .trailing)
            Text(file.importedAt.formatted(.dateTime.day().month(.abbreviated).year().locale(DS.locale)))
                .frame(width: FileColumns.date, alignment: .trailing)

            HStack(spacing: DS.Space.xxs) {
                if isHovered && available {
                    Button(action: onPreview) { Image(systemName: "eye") }
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .help("Aperçu rapide (Espace)")
                    Button { library.revealInFinder(file) } label: { Image(systemName: "folder") }
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .help("Afficher dans le Finder")
                    Menu { menuItems } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .fixedSize()
                }
            }
            .frame(width: FileColumns.actions, alignment: .trailing)
            .transition(.opacity)
        }
        .font(DS.Typography.caption)
        .monospacedDigit()
        .foregroundStyle(DS.Palette.inkSecondary)
        .padding(.horizontal, DS.Space.xs)
        .frame(height: 44)
        .background(isSelected ? DS.Palette.surfaceRaised : (isHovered ? DS.Palette.hoverFill : .clear),
                    in: RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                .strokeBorder(isSelected ? DS.Palette.strokeStrong : .clear, lineWidth: DS.Stroke.hairline)
        )
        .contentShape(RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous))
        .onTapGesture(count: 2, perform: onOpen)
        .onTapGesture(count: 1, perform: onSelect)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
        .motion(DS.Motion.micro, value: isSelected)
        .contextMenu { menuItems }
        .draggable(library.url(for: file) ?? URL(fileURLWithPath: "/"))
        .help(file.relativePath)
        .confirmationDialog("Placer « \(file.fileName) » dans la corbeille ?", isPresented: $isConfirmingDelete) {
            Button("Mettre à la corbeille", role: .destructive) { library.moveToTrash(file) }
        } message: {
            Text("Le fichier reste récupérable depuis la corbeille du Finder.")
        }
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

// MARK: - Ligne note

private struct LibraryNoteRow: View {
    @Environment(VaultService.self) private var vault
    @Environment(AppRouter.self) private var router
    let note: VaultNote
    let isIndex: Bool

    @State private var isHovered = false

    /// Tags utiles (hors tag technique `chps/<code>` déjà exprimé par le groupe).
    private var displayTags: [String] {
        Array(note.tags.filter { !$0.hasPrefix("chps/") }.prefix(2))
    }

    var body: some View {
        Button {
            router.openNote(note.path)
        } label: {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: isIndex ? "star.fill" : "doc.text")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isIndex ? DS.Palette.accent : DS.Palette.inkTertiary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.title)
                        .font(DS.Typography.bodyEmphasis)
                        .foregroundStyle(DS.Palette.ink)
                        .lineLimit(1)
                    Text(note.excerpt.isEmpty ? "Note vide" : note.excerpt)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ForEach(displayTags, id: \.self) { tag in
                    Tag(text: "#\(tag)")
                }
                Text(note.folder.isEmpty ? "/" : note.folder)
                    .font(DS.Typography.codeSmall)
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: 160, alignment: .trailing)
                Text(note.modified.formatted(.relative(presentation: .named).locale(DS.locale)))
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .lineLimit(1)
                    .frame(width: 96, alignment: .trailing)
                HStack(spacing: DS.Space.xxs) {
                    if isHovered {
                        Button {
                            router.openNote(note.path, startEditing: true)
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .help("Modifier")
                        Button {
                            vault.openInObsidian(note.path)
                        } label: {
                            Image(systemName: "arrow.up.forward.app")
                        }
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .help("Ouvrir dans Obsidian")
                    }
                }
                .frame(width: 56, alignment: .trailing)
                .transition(.opacity)
            }
            .padding(.horizontal, DS.Space.xs)
            .frame(height: 48)
            .hoverRow(isHovered: $isHovered)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Lire") { router.openNote(note.path) }
            Button("Modifier") { router.openNote(note.path, startEditing: true) }
            Button("Ouvrir dans Obsidian") { vault.openInObsidian(note.path) }
            Button("Afficher dans le Finder") {
                if let url = vault.url(for: note.path) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
        .help(note.path)
    }
}

// MARK: - Éléments partagés

private struct LibrarySearchField: View {
    @Binding var text: String
    let prompt: String

    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(DS.Palette.inkTertiary)
                .frame(width: 18)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(DS.Typography.body)
                .focused($isFocused)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(width: 240, height: 32)
        .cardSurface(radius: DS.Radius.field,
                     fill: isFocused || isHovered ? DS.Palette.surfaceRaised : DS.Palette.surface,
                     stroke: isFocused ? DS.Palette.strokeStrong : DS.Palette.hairline)
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
        .motion(DS.Motion.micro, value: isFocused)
        .motion(DS.Motion.micro, value: text.isEmpty)
    }
}

private struct LibraryEmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder let actions: Actions

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title).font(DS.Typography.title).foregroundStyle(DS.Palette.ink)
            } icon: {
                Image(systemName: symbol)
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
        } description: {
            Text(message)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkSecondary)
                .frame(maxWidth: 420)
        } actions: {
            actions
        }
        .frame(maxWidth: .infinity, minHeight: 320)
        .cardSurface()
    }
}

/// Zone de dépôt active seulement quand une UE précise est sélectionnée.
private struct OptionalFileDropZone: ViewModifier {
    let course: Course?

    func body(content: Content) -> some View {
        if let course {
            content.fileDropZone(for: course)
        } else {
            content
        }
    }
}
