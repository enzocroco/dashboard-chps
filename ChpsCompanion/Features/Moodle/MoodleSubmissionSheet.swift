import AppKit
import SwiftUI

/// Dépôt de fichiers dans un devoir Moodle, en deux temps comme dans le serveur MCP :
/// 1. contrôle (format, taille, nombre, dépôt existant) et récapitulatif — rien n'est envoyé ;
/// 2. envoi après confirmation explicite, puis relecture de la page Moodle pour le prouver.
struct MoodleSubmissionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MoodleService.self) private var moodle
    let request: MoodleSubmissionRequest

    @State private var files: [URL] = []
    @State private var mode: MoodleSubmissionMode = .add
    @State private var plan: MoodleSubmissionPlan?
    @State private var result: MoodleSubmissionResult?
    @State private var acceptStatement = false
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var isTargeted = false
    @State private var dashPhase: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(DS.Palette.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.lg) {
                    if let result {
                        resultView(result)
                    } else if let plan {
                        review(plan)
                    } else {
                        chooser
                    }
                    if let errorMessage {
                        HStack(alignment: .top, spacing: DS.Space.xs) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(DS.Palette.accent)
                                .frame(width: 18)
                            Text(errorMessage)
                                .font(DS.Typography.body)
                                .foregroundStyle(DS.Palette.ink)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(DS.Space.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardSurface(radius: DS.Radius.row, fill: DS.Palette.accentSoft, stroke: .clear)
                        .transition(.opacity)
                    }
                }
                .padding(DS.Space.xl)
                .motion(DS.Motion.panel, value: plan?.id)
                .motion(DS.Motion.panel, value: result != nil)
                .motion(DS.Motion.micro, value: errorMessage)
            }
            Divider().overlay(DS.Palette.hairline)
            footer
        }
        .frame(width: 600, height: 640)
        .background(DS.Palette.canvas)
        .interactiveDismissDisabled(isWorking)
    }

    // MARK: En-tête & pied

    private var header: some View {
        HStack(alignment: .top, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text("Déposer sur Moodle")
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Palette.ink)
                Text(request.title)
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkSecondary)
                    .lineLimit(2)
            }
            Spacer()
            Button {
                NSWorkspace.shared.open(request.assignmentURL)
            } label: {
                Label("Page du devoir", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.tactile(.ghost, size: .small))
        }
        .padding(DS.Space.xl)
    }

    private var footer: some View {
        HStack(spacing: DS.Space.sm) {
            if isWorking {
                ProgressView().controlSize(.small)
                Text(plan == nil ? "Vérification sur Moodle…" : "Envoi et vérification…")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
            Spacer()
            if result != nil {
                Button("Ouvrir le devoir") { NSWorkspace.shared.open(request.assignmentURL) }
                    .buttonStyle(.tactile(.secondary))
                Button("Terminé") { dismiss() }
                    .buttonStyle(.tactile(.primary))
                    .keyboardShortcut(.defaultAction)
            } else if let plan {
                Button("Modifier") {
                    self.plan = nil
                    errorMessage = nil
                }
                .buttonStyle(.tactile(.secondary))
                .disabled(isWorking)
                Button {
                    send(plan)
                } label: {
                    Label("Déposer \(plan.files.count) fichier\(plan.files.count > 1 ? "s" : "")", systemImage: "tray.and.arrow.up")
                }
                .buttonStyle(.tactile(.accent))
                .disabled(isWorking || (!plan.statement.isEmpty && !acceptStatement))
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Annuler") { dismiss() }
                    .buttonStyle(.tactile(.secondary))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button("Vérifier avant envoi", action: prepare)
                    .buttonStyle(.tactile(.primary))
                    .disabled(files.isEmpty || isWorking)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, DS.Space.xl)
        .frame(height: 64)
    }

    // MARK: 1. Choix des fichiers

    private var chooser: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            VStack(spacing: DS.Space.xs) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(isTargeted ? DS.Palette.accent : DS.Palette.inkTertiary)
                    .symbolEffect(.bounce, value: isTargeted)
                Text("Glisse tes fichiers ici")
                    .font(DS.Typography.bodyEmphasis)
                    .foregroundStyle(DS.Palette.ink)
                Text("Un dossier doit d'abord être compressé en ZIP.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
                Button("Choisir des fichiers…", action: choose)
                    .buttonStyle(.tactile(.secondary, size: .small))
                    .padding(.top, DS.Space.xxs)
            }
            .frame(maxWidth: .infinity)
            .padding(DS.Space.xl)
            .background(isTargeted ? DS.Palette.accentSoft : DS.Palette.surface,
                        in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(isTargeted ? DS.Palette.accent : DS.Palette.strokeStrong,
                                  style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, lineCap: .round,
                                                     dash: [8, 6], dashPhase: dashPhase))
            )
            .dropDestination(for: URL.self) { urls, _ in
                add(urls.filter(\.isFileURL))
                return true
            } isTargeted: { targeted in
                isTargeted = targeted
                dashPhase = 0
                if targeted {
                    withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) { dashPhase = -28 }
                }
            }
            .motion(DS.Motion.micro, value: isTargeted)

            if !files.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    SectionLabel(text: "Fichiers à envoyer").padding(.horizontal, DS.Space.sm)
                    ForEach(files, id: \.self) { url in
                        SelectedFileRow(url: url) { files.removeAll { $0 == url } }
                    }
                }
                .transition(.opacity)
            }

            VStack(alignment: .leading, spacing: DS.Space.xs) {
                SectionLabel(text: "Fichiers déjà déposés sur Moodle")
                PillPicker(options: MoodleSubmissionMode.allCases, selection: $mode, size: .small) { Text($0.title) }
                Text(mode == .add
                     ? "Les fichiers déjà déposés sont conservés."
                     : "Tous les fichiers déjà déposés seront supprimés et remplacés.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(mode == .add ? DS.Palette.inkTertiary : DS.Palette.accent)
            }
        }
        .motion(DS.Motion.panel, value: files)
    }

    // MARK: 2. Récapitulatif

    private func review(_ plan: MoodleSubmissionPlan) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "info.circle")
                    .foregroundStyle(DS.Palette.inkSecondary)
                    .frame(width: 18)
                Text("Rien n'a encore été envoyé. Vérifie ce récapitulatif avant de confirmer.")
                    .font(DS.Typography.bodyEmphasis)
                    .foregroundStyle(DS.Palette.ink)
            }

            recapBlock(title: plan.title) {
                ForEach(plan.dates, id: \.self) { line in
                    Text(line)
                        .font(DS.Typography.body)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkSecondary)
                }
                ForEach(Array(plan.status.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                        Text(row.label)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .frame(width: 160, alignment: .leading)
                        Text(row.value)
                            .font(DS.Typography.body)
                            .monospacedDigit()
                            .foregroundStyle(DS.Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            recapBlock(title: "Fichiers à envoyer") {
                ForEach(plan.files, id: \.self) { file in
                    fileLine(name: file.name, size: file.size, symbol: "doc")
                }
            }

            if !plan.existing.isEmpty {
                recapBlock(title: "Déjà déposés") {
                    ForEach(plan.existing, id: \.self) { file in
                        fileLine(name: file.filename, size: file.size, symbol: "doc.badge.clock")
                            .strikethrough(plan.mode == .replace, color: DS.Palette.accent)
                    }
                    Text(plan.mode == .replace ? "Ils seront SUPPRIMÉS et remplacés." : "Ils seront conservés.")
                        .font(DS.Typography.caption)
                        .foregroundStyle(plan.mode == .replace ? DS.Palette.accent : DS.Palette.inkTertiary)
                }
            }

            if !plan.notice.isEmpty {
                recapBlock(title: "Avertissement du site") {
                    Text(plan.notice)
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !plan.statement.isEmpty {
                Toggle(isOn: $acceptStatement) {
                    Text(plan.statement)
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)
                .padding(DS.Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface(radius: DS.Radius.row, fill: DS.Palette.surfaceRaised,
                             stroke: acceptStatement ? DS.Palette.hairline : DS.Palette.accent)
                .motion(DS.Motion.micro, value: acceptStatement)
            }
        }
    }

    private func recapBlock<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(title)
                .font(DS.Typography.cardTitle)
                .foregroundStyle(DS.Palette.ink)
            content()
        }
        .padding(DS.Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(radius: DS.Radius.row)
    }

    private func fileLine(name: String, size: Int, symbol: String) -> some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(DS.Palette.inkSecondary)
                .frame(width: 18)
            Text(name)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: DS.Space.xs)
            Text(MoodleClient.human(size))
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Palette.inkTertiary)
        }
    }

    // MARK: 3. Résultat

    private func resultView(_ result: MoodleSubmissionResult) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            HStack(alignment: .top, spacing: DS.Space.sm) {
                Image(systemName: result.isDraft ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(result.isDraft ? DS.Palette.accent : DS.Palette.success)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(result.isDraft ? "Enregistré en brouillon seulement" : "Dépôt confirmé sur Moodle")
                        .font(DS.Typography.title)
                        .foregroundStyle(DS.Palette.ink)
                    Text(result.isDraft
                         ? "Ce devoir exige une validation finale, souvent irréversible, à faire toi-même dans le navigateur."
                         : "Les fichiers apparaissent bien sur la page du devoir.")
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !result.status.isEmpty {
                recapBlock(title: "État du devoir sur Moodle") {
                    ForEach(Array(result.status.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                            Text(row.label)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Palette.inkTertiary)
                                .frame(width: 160, alignment: .leading)
                            Text(row.value)
                                .font(DS.Typography.body)
                                .monospacedDigit()
                                .foregroundStyle(DS.Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func add(_ urls: [URL]) {
        for url in urls where !files.contains(url) {
            files.append(url)
        }
        errorMessage = nil
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Ajouter"
        panel.message = "Fichiers à déposer dans « \(request.title) »"
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    private func prepare() {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        acceptStatement = false
        let files = files, mode = mode, link = request.assignmentURL
        Task {
            defer { isWorking = false }
            do {
                plan = try await moodle.prepareSubmission(assignment: link, files: files, mode: mode)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func send(_ plan: MoodleSubmissionPlan) {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        let accept = acceptStatement
        Task {
            defer { isWorking = false }
            do {
                result = try await moodle.submit(plan, acceptStatement: accept)
            } catch {
                errorMessage = error.localizedDescription
                // Un récapitulatif périmé ne doit pas être renvoyé tel quel.
                if (error as? MoodleError).map({ if case .refused = $0 { true } else { false } }) == true {
                    self.plan = nil
                }
            }
        }
    }
}

private struct SelectedFileRow: View {
    let url: URL
    let onRemove: () -> Void
    @State private var isHovered = false

    private var size: Int? { try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize }

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: "doc")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(DS.Palette.inkSecondary)
                .frame(width: 18)
            Text(url.lastPathComponent)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: DS.Space.xs)
            if let size {
                Text(MoodleClient.human(size))
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
            Button(action: onRemove) {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle(diameter: 20))
            .opacity(isHovered ? 1 : 0)
            .help("Retirer")
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 36)
        .hoverRow(isHovered: $isHovered)
    }
}
