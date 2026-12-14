import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Rédaction d'un message (nouveau, réponse, transfert, brouillon), envoyé par le webmail URCA.
struct MailComposeSheet: View {
    @Environment(MailService.self) private var mail
    @Environment(\.dismiss) private var dismiss
    let mode: MailComposeMode

    @State private var draft: MailDraft?
    @State private var loadError: String?
    @State private var sendError: String?
    @State private var isSending = false
    @State private var showsCopies = false
    @State private var uploading: [String] = []
    @State private var isDropTargeted = false
    @State private var showsImporter = false
    @State private var showsQuote = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case to, cc, bcc, subject, body }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(DS.Palette.hairline).frame(height: DS.Stroke.hairline)
            if let draft {
                form(draft)
            } else if let loadError {
                ContentUnavailableView("Rédaction impossible", systemImage: "exclamationmark.triangle", description: Text(loadError))
                    .frame(maxHeight: .infinity)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 720, height: 640)
        .background(DS.Palette.surface)
        .task { await load() }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { attach(urls) }
        }
    }

    private var title: String {
        switch mode {
        case .new: "Nouveau message"
        case .reply: "Répondre"
        case .replyAll: "Répondre à tous"
        case .forward: "Transférer"
        case .draft: "Brouillon"
        }
    }

    private var header: some View {
        HStack(spacing: DS.Space.xs) {
            Text(title)
                .font(DS.Typography.cardTitle)
                .foregroundStyle(DS.Palette.ink)
            Spacer()
            if let sendError {
                Text(sendError)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.accent)
                    .lineLimit(2)
                    .frame(maxWidth: 280, alignment: .trailing)
            }
            Button("Annuler") { dismiss() }
                .buttonStyle(.tactile(.ghost, size: .small))
                .keyboardShortcut(.cancelAction)
            Button {
                Task { await save() }
            } label: {
                Label("Brouillon", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.tactile(.secondary, size: .small))
            .keyboardShortcut("s", modifiers: .command)
            .disabled(draft == nil || isSending || !uploading.isEmpty)
            .help("Enregistrer dans Brouillons (⌘S)")
            Button {
                Task { await send() }
            } label: {
                if isSending {
                    ProgressView().controlSize(.mini)
                } else {
                    Label("Envoyer", systemImage: "paperplane.fill")
                }
            }
            .buttonStyle(.tactile(.accent, size: .small))
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canSend)
            .help("Envoyer (⌘↩)")
        }
        .padding(.horizontal, DS.Space.lg)
        .frame(height: 52)
    }

    private var canSend: Bool {
        guard let draft, !isSending, uploading.isEmpty else { return false }
        return !(draft.to + draft.cc + draft.bcc).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private func form(_ current: MailDraft) -> some View {
        let binding = Binding<MailDraft>(get: { draft ?? current }, set: { draft = $0 })
        VStack(alignment: .leading, spacing: 0) {
            if current.identities.count > 1 {
                row("De") {
                    Picker("", selection: binding.identityID) {
                        ForEach(current.identities) { identity in
                            Text(identity.label).tag(identity.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    Spacer()
                }
            }
            row("À") {
                RecipientField(text: binding.to, placeholder: "destinataire@etudiant.univ-reims.fr")
                    .focused($focus, equals: .to)
                if !showsCopies {
                    Button("Cc / Cci") { showsCopies = true }
                        .buttonStyle(.tactile(.ghost, size: .small))
                }
            }
            if showsCopies || !current.cc.isEmpty || !current.bcc.isEmpty {
                row("Cc") { RecipientField(text: binding.cc, placeholder: "").focused($focus, equals: .cc) }
                row("Cci") { RecipientField(text: binding.bcc, placeholder: "").focused($focus, equals: .bcc) }
            }
            row("Objet") {
                TextField("", text: binding.subject)
                    .textFieldStyle(.plain)
                    .font(DS.Typography.bodyEmphasis)
                    .focused($focus, equals: .subject)
            }

            TextEditor(text: binding.body)
                .font(DS.Typography.body)
                .scrollContentBackground(.hidden)
                .focused($focus, equals: .body)
                .padding(.horizontal, DS.Space.md)
                .padding(.vertical, DS.Space.sm)
                .frame(maxHeight: .infinity)

            if !current.quote.isEmpty {
                quoteSection(current)
            }
            attachmentsBar(current)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(DS.Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(DS.Palette.accentSoft.opacity(0.4), in: RoundedRectangle(cornerRadius: DS.Radius.card))
                    .overlay(Label("Déposer pour joindre", systemImage: "paperclip")
                        .font(DS.Typography.bodyEmphasis)
                        .foregroundStyle(DS.Palette.accent))
                    .padding(DS.Space.xs)
                    .allowsHitTesting(false)
            }
        }
        .motion(DS.Motion.micro, value: isDropTargeted)
        .dropDestination(for: URL.self) { urls, _ in
            attach(urls.filter(\.isFileURL))
            return true
        } isTargeted: { isDropTargeted = $0 }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.sm) {
                Text(label)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .frame(width: 40, alignment: .leading)
                content()
            }
            .padding(.horizontal, DS.Space.lg)
            .frame(minHeight: 40)
            Rectangle().fill(DS.Palette.hairline).frame(height: DS.Stroke.hairline)
        }
    }

    private func quoteSection(_ current: MailDraft) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button {
                showsQuote.toggle()
            } label: {
                Label(showsQuote ? "Masquer le message d'origine" : "Message d'origine (joint à la suite)",
                      systemImage: showsQuote ? "chevron.down" : "chevron.right")
                    .font(DS.Typography.caption)
            }
            .buttonStyle(.tactile(.ghost, size: .small))
            if showsQuote {
                ScrollView {
                    Text(current.quoteIsHTML ? MailText.text(fromHTML: current.quote) : current.quote)
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 160)
                .padding(DS.Space.sm)
                .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceSunken)
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .padding(.bottom, DS.Space.xs)
        .motion(DS.Motion.panel, value: showsQuote)
    }

    private func attachmentsBar(_ current: MailDraft) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(DS.Palette.hairline).frame(height: DS.Stroke.hairline)
            HStack(spacing: DS.Space.xs) {
                Button {
                    showsImporter = true
                } label: {
                    Image(systemName: "paperclip")
                }
                .buttonStyle(.icon)
                .help("Joindre des fichiers (ou glisse-les ici)")
                ScrollView(.horizontal) {
                    HStack(spacing: DS.Space.xs) {
                        ForEach(current.attachments) { attachment in
                            AttachmentPill(name: attachment.name, detail: attachment.sizeText) {
                                Task { await remove(attachment) }
                            }
                        }
                        ForEach(uploading, id: \.self) { name in
                            AttachmentPill(name: name, detail: "Envoi…", onRemove: nil)
                        }
                    }
                }
                .scrollIndicators(.never)
                if current.attachments.isEmpty && uploading.isEmpty {
                    Text("Aucune pièce jointe · \(ByteCountFormatter.string(fromByteCount: Int64(current.maxFileSize), countStyle: .file)) max.")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
            }
            .padding(.horizontal, DS.Space.lg)
            .frame(height: 48)
        }
    }

    // MARK: Actions

    private func load() async {
        do {
            var loaded = try await mail.compose(mode)
            if case .new(let to, _) = mode, loaded.to.isEmpty { loaded.to = to }
            draft = loaded
            focus = loaded.to.isEmpty ? .to : .body
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func attach(_ urls: [URL]) {
        guard let snapshot = draft else { return }
        for url in urls {
            let name = url.lastPathComponent
            uploading.append(name)
            Task {
                defer { uploading.removeAll { $0 == name } }
                do {
                    let attachment = try await mail.attach(url, to: snapshot)
                    draft?.attachments.append(attachment)
                } catch {
                    sendError = error.localizedDescription
                }
            }
        }
    }

    private func remove(_ attachment: ComposeAttachment) async {
        guard let draft else { return }
        do {
            try await mail.removeAttachment(attachment, from: draft)
            self.draft?.attachments.removeAll { $0.id == attachment.id }
        } catch {
            sendError = error.localizedDescription
        }
    }

    private func send() async {
        guard let draft, canSend else { return }
        isSending = true
        sendError = nil
        defer { isSending = false }
        do {
            try await mail.send(draft)
            dismiss()
        } catch {
            sendError = error.localizedDescription
        }
    }

    private func save() async {
        guard let current = draft else { return }
        isSending = true
        sendError = nil
        defer { isSending = false }
        do {
            if let id = try await mail.saveDraft(current), !id.isEmpty { draft?.draftSaveID = id }
        } catch {
            sendError = error.localizedDescription
        }
    }
}

// MARK: - Destinataires avec suggestions

/// Champ d'adresses séparées par des virgules ; suggère des contacts (carnet du webmail) pour l'adresse en cours.
private struct RecipientField: View {
    @Environment(MailService.self) private var mail
    @Binding var text: String
    let placeholder: String
    @State private var suggestions: [String] = []
    @State private var highlighted = 0

    private var currentToken: String {
        (text.components(separatedBy: ",").last ?? "").trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(DS.Typography.body)
            .onKeyPress(.downArrow) {
                guard !suggestions.isEmpty else { return .ignored }
                highlighted = min(highlighted + 1, suggestions.count - 1)
                return .handled
            }
            .onKeyPress(.upArrow) {
                guard !suggestions.isEmpty else { return .ignored }
                highlighted = max(highlighted - 1, 0)
                return .handled
            }
            .onKeyPress(.tab) {
                guard let choice = suggestions[safe: highlighted] else { return .ignored }
                pick(choice)
                return .handled
            }
            .onSubmit {
                if let choice = suggestions[safe: highlighted] { pick(choice) }
            }
            .task(id: currentToken) {
                let token = currentToken
                guard token.count >= 2, !token.contains("@") || !token.hasSuffix(">") else {
                    suggestions = []
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                let found = await mail.autocomplete(token)
                guard !Task.isCancelled else { return }
                suggestions = Array(found.prefix(6))
                highlighted = 0
            }
            .popover(isPresented: Binding(get: { !suggestions.isEmpty }, set: { if !$0 { suggestions = [] } }),
                     attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    ForEach(Array(suggestions.enumerated()), id: \.offset) { index, suggestion in
                        Button {
                            pick(suggestion)
                        } label: {
                            Text(suggestion)
                                .font(DS.Typography.body)
                                .foregroundStyle(DS.Palette.ink)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, DS.Space.xs)
                                .frame(height: 28)
                                .background(index == highlighted ? DS.Palette.hoverFill : .clear,
                                            in: RoundedRectangle(cornerRadius: DS.Radius.badge))
                        }
                        .buttonStyle(.plain)
                        .onHover { if $0 { highlighted = index } }
                    }
                }
                .padding(DS.Space.xs)
                .frame(width: 360)
            }
    }

    private func pick(_ suggestion: String) {
        var parts = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if !parts.isEmpty { parts.removeLast() }
        parts.append(suggestion)
        text = parts.filter { !$0.isEmpty }.joined(separator: ", ") + ", "
        suggestions = []
    }
}

private struct AttachmentPill: View {
    let name: String
    let detail: String
    let onRemove: (() -> Void)?
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: "doc")
                .foregroundStyle(DS.Palette.inkSecondary)
            Text(name)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.ink)
                .lineLimit(1)
            if !detail.isEmpty {
                Text(detail)
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
            if let onRemove, isHovered {
                Button(action: onRemove) { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle(diameter: 16))
                    .help("Retirer")
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 28)
        .frame(maxWidth: 240)
        .background(DS.Palette.surfaceSunken, in: Capsule())
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
    }
}
