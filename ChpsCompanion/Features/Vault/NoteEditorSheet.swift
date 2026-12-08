import SwiftUI

/// Lecture / édition d'une note du Vault, avec enregistrement automatique et détection des
/// modifications faites en parallèle dans Obsidian.
struct NoteEditorSheet: View {
    @Environment(VaultService.self) private var vault
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable, Hashable {
        case preview = "Aperçu", edit = "Édition"
    }

    enum SaveState: Equatable {
        case saved, pending, failed(String)
    }

    @State private var path: String
    @State private var history: [String] = []
    @State private var text = ""
    /// Contenu tel qu'il est sur disque (dernier chargement ou enregistrement).
    @State private var baseline = ""
    @State private var mode: Mode
    @State private var saveState: SaveState = .saved
    @State private var saveTask: Task<Void, Never>?
    @State private var externalVersion: String?
    @State private var loadError: String?
    @FocusState private var isEditorFocused: Bool

    init(path: String, startEditing: Bool = false) {
        _path = State(initialValue: path)
        _mode = State(initialValue: startEditing ? .edit : .preview)
    }

    private var note: VaultNote? { vault.note(at: path) }
    private var isDirty: Bool { text != baseline }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(DS.Palette.hairline)
            if let externalVersion {
                conflictBanner(externalVersion)
            }
            content
        }
        .frame(minWidth: 760, idealWidth: 880, minHeight: 560, idealHeight: 720)
        .background(DS.Palette.surface)
        .onAppear(perform: load)
        .onChange(of: text) { scheduleSave() }
        .onChange(of: vault.revision) { handleExternalChange() }
        .onDisappear { saveNow() }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "chps-note" else { return .systemAction }
            let target = url.absoluteString.dropFirst("chps-note:".count).removingPercentEncoding ?? ""
            if let destination = vault.resolve(wikilink: String(target)) {
                navigate(to: destination.path)
            }
            return .handled
        })
    }

    // MARK: En-tête

    private var header: some View {
        HStack(spacing: DS.Space.md) {
            if !history.isEmpty {
                Button {
                    if let previous = history.popLast() { open(previous) }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.icon)
                .keyboardShortcut("[", modifiers: .command)
                .help("Note précédente (⌘[)")
            }
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(note?.title ?? (path as NSString).lastPathComponent)
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                HStack(spacing: DS.Space.xs) {
                    Text(path)
                        .font(DS.Typography.codeSmall)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    saveIndicator
                }
            }
            Spacer()
            PillPicker(options: Mode.allCases, selection: $mode, size: .small) { Text($0.rawValue) }
            Button("Enregistrer") { saveNow() }
                .keyboardShortcut("s", modifiers: .command)
                .hidden()
                .frame(width: 0)
            Button {
                saveNow()
                vault.openInObsidian(path)
            } label: {
                Label("Obsidian", systemImage: "arrow.up.forward.app")
            }
            .buttonStyle(.tactile(.secondary, size: .small))
            .help("Ouvrir dans Obsidian")
            Button("Fermer") { dismiss() }
                .buttonStyle(.tactile(.primary, size: .small))
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.vertical, DS.Space.md)
    }

    @ViewBuilder
    private var saveIndicator: some View {
        switch saveState {
        case .saved:
            Label("Enregistré", systemImage: "checkmark")
                .foregroundStyle(DS.Palette.inkTertiary)
        case .pending:
            Label("Modifié", systemImage: "circle.fill")
                .foregroundStyle(DS.Palette.inkSecondary)
                .imageScale(.small)
        case .failed(let message):
            Label("Échec de l'enregistrement", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(DS.Palette.accent)
                .help(message)
        }
    }

    // MARK: Contenu

    @ViewBuilder
    private var content: some View {
        if let loadError {
            ContentUnavailableView("Note introuvable", systemImage: "doc.questionmark",
                                   description: Text(loadError))
        } else {
            switch mode {
            case .preview:
                ScrollView {
                    MarkdownPreview(text: text) { line in
                        text = MarkdownBlock.toggleCheckbox(in: text, line: line)
                    }
                    .padding(DS.Space.xxl)
                    .frame(maxWidth: .infinity)
                }
                .onTapGesture(count: 2) { mode = .edit }
            case .edit:
                TextEditor(text: $text)
                    .font(.system(size: 13, design: .monospaced))
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, DS.Space.xl)
                    .padding(.vertical, DS.Space.md)
                    .focused($isEditorFocused)
                    .onAppear { isEditorFocused = true }
            }
        }
    }

    private func conflictBanner(_ diskVersion: String) -> some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(DS.Palette.accent)
                .frame(width: 18)
            Text("Cette note a été modifiée dans Obsidian pendant que tu l'éditais.")
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.ink)
            Spacer()
            Button("Garder ma version") {
                externalVersion = nil
                baseline = diskVersion
                saveNow()
            }
            .buttonStyle(.tactile(.secondary, size: .small))
            Button("Recharger") {
                externalVersion = nil
                text = diskVersion
                baseline = diskVersion
                saveState = .saved
            }
            .buttonStyle(.tactile(.accent, size: .small))
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.vertical, DS.Space.sm)
        .background(DS.Palette.accentSoft)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: Chargement / enregistrement

    private func load() { open(path) }

    private func open(_ newPath: String) {
        path = newPath
        externalVersion = nil
        do {
            let content = try vault.read(newPath)
            text = content
            baseline = content
            loadError = nil
            saveState = .saved
        } catch {
            loadError = "« \(newPath) » n'a pas pu être lue : \(error.localizedDescription)"
        }
    }

    private func navigate(to newPath: String) {
        guard newPath != path else { return }
        saveNow()
        history.append(path)
        open(newPath)
    }

    private func scheduleSave() {
        guard isDirty, loadError == nil else { return }
        saveState = .pending
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    private func saveNow() {
        saveTask?.cancel()
        guard isDirty, loadError == nil, externalVersion == nil else { return }
        do {
            try vault.write(text, to: path)
            baseline = text
            saveState = .saved
        } catch {
            saveState = .failed(error.localizedDescription)
        }
    }

    /// Réagit aux écritures extérieures (Obsidian, Git, Finder).
    private func handleExternalChange() {
        guard vault.changedPaths.contains(path), loadError == nil else { return }
        guard let disk = try? vault.read(path) else {
            loadError = "La note a été déplacée ou supprimée en dehors de l'app."
            return
        }
        if disk == text || disk == baseline { return } // notre propre écriture, ou rien de neuf
        if isDirty {
            withAnimation(DS.Motion.panel) { externalVersion = disk }
        } else {
            text = disk
            baseline = disk
        }
    }
}
