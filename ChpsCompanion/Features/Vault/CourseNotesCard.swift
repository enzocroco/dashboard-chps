import SwiftUI

/// Notes Obsidian liées à une UE : dossier associé, note index et notes taguées `#chps/<code>`.
struct CourseNotesCard: View {
    @Environment(VaultService.self) private var vault
    @Environment(AppRouter.self) private var router
    @Bindable var course: Course

    @State private var isCreating = false
    @State private var draftTitle = ""
    @State private var creationError: String?
    @FocusState private var isDraftFocused: Bool

    private let visibleLimit = 8

    var body: some View {
        let notes = vault.notes(for: course)

        DashboardCard(title: "Notes Obsidian", subtitle: subtitle(count: notes.count)) {
            if vault.isConnected {
                HStack(spacing: DS.Space.xs) {
                    linkMenu
                    Button {
                        withAnimation(DS.Motion.micro) { isCreating = true }
                        isDraftFocused = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(IconButtonStyle(diameter: 24))
                    .help("Nouvelle note pour \(course.code)")
                }
            }
        } content: {
            if !vault.isConnected {
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    Text("Connecte ton Vault pour lire et écrire tes notes de cours depuis cette fiche.")
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.inkSecondary)
                    SettingsLink { Text("Connecter le Vault…") }
                        .buttonStyle(.tactile(.secondary, size: .small))
                }
            } else {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    if isCreating { creationField }
                    if notes.isEmpty && !isCreating {
                        Text("Aucune note liée. Associe un dossier (menu ⋯) ou tague tes notes #\(VaultService.tag(for: course)).")
                            .font(DS.Typography.body)
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(notes.prefix(visibleLimit)) { note in
                        NoteRow(note: note, isIndex: note.path == course.vaultIndexNote)
                    }
                    if notes.count > visibleLimit {
                        Text("+ \(notes.count - visibleLimit) autres notes · ⌘K pour chercher")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .padding(.horizontal, DS.Space.sm)
                    }
                }
                .motion(DS.Motion.panel, value: notes.map(\.id))
            }
        }
    }

    private func subtitle(count: Int) -> String? {
        guard vault.isConnected else { return nil }
        if let folder = course.vaultFolder { return "\(count) note\(count > 1 ? "s" : "") · \(folder)" }
        return "\(count) note\(count > 1 ? "s" : "") · tag #\(VaultService.tag(for: course))"
    }

    private var linkMenu: some View {
        Menu {
            Menu("Dossier associé") {
                Button("Aucun") { course.vaultFolder = nil }
                Divider()
                ForEach(vault.folders, id: \.self) { folder in
                    Button(folder) { course.vaultFolder = folder }
                }
            }
            Menu("Note index") {
                Button("Aucune") { course.vaultIndexNote = nil }
                Divider()
                ForEach(vault.notes(for: course)) { note in
                    Button(note.title) { course.vaultIndexNote = note.path }
                }
            }
            if let index = course.vaultIndexNote {
                Divider()
                Button("Ouvrir la note index") { router.openNote(index) }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(IconButtonStyle(diameter: 24))
        .fixedSize()
        .help("Associer un dossier ou une note index")
    }

    private var creationField: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: "doc.badge.plus")
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .frame(width: 18)
                TextField("Titre de la note", text: $draftTitle)
                    .textFieldStyle(.plain)
                    .font(DS.Typography.body)
                    .focused($isDraftFocused)
                    .onSubmit(create)
                    .onExitCommand { cancelCreation() }
                Keycap(text: "↵")
            }
            .padding(.horizontal, DS.Space.sm)
            .frame(height: 36)
            .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceRaised, stroke: DS.Palette.strokeStrong)
            if let creationError {
                Text(creationError)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.accent)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func create() {
        do {
            let path = try vault.createNote(title: draftTitle, for: course)
            cancelCreation()
            router.openNote(path, startEditing: true)
            Task { await vault.refresh() }
        } catch {
            creationError = error.localizedDescription
        }
    }

    private func cancelCreation() {
        withAnimation(DS.Motion.micro) { isCreating = false }
        draftTitle = ""
        creationError = nil
    }
}

private struct NoteRow: View {
    @Environment(VaultService.self) private var vault
    @Environment(AppRouter.self) private var router
    let note: VaultNote
    let isIndex: Bool

    @State private var isHovered = false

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
                    Text(note.excerpt.isEmpty ? note.folder : note.excerpt)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: DS.Space.xs)
                if isHovered {
                    Button {
                        vault.openInObsidian(note.path)
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                    }
                    .buttonStyle(IconButtonStyle(diameter: 24))
                    .help("Ouvrir dans Obsidian")
                    .transition(.opacity)
                }
                Text(note.modified.formatted(.relative(presentation: .named).locale(DS.locale)))
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, DS.Space.sm)
            .frame(height: 44)
            .hoverRow(isHovered: $isHovered)
        }
        .buttonStyle(.plain)
        .help(note.path)
    }
}
