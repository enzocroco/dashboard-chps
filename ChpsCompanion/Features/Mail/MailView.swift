import AppKit
import SwiftUI

/// Section Mails (⌘7) : webmail étudiant URCA en trois colonnes (dossiers, messages, lecture).
struct MailView: View {
    @Environment(MailService.self) private var mail
    @Environment(MoodleService.self) private var moodle
    @State private var compose: MailComposeRequest?

    var body: some View {
        Group {
            switch mail.status {
            case .connected:
                HStack(spacing: 0) {
                    MailFolderColumn(onCompose: { compose = MailComposeRequest(mode: .new()) })
                        .frame(width: 208)
                    divider
                    MailListColumn(compose: $compose)
                        .frame(minWidth: 280, idealWidth: 344, maxWidth: 376)
                    divider
                    MailReaderPane(compose: $compose)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .clipped()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .connecting:
                ProgressView("Connexion au webmail URCA…")
                    .controlSize(.small)
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                MailFailureState(message: message)
            case .disconnected:
                MailConnectCard()
            }
        }
        .background(DS.Palette.canvas)
        .overlay(alignment: .bottom) {
            if let toast = mail.toast {
                ImportToast(message: toast) { mail.clearToast() }
                    .padding(.bottom, DS.Space.xl)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .motion(DS.Motion.panel, value: mail.toast)
        .sheet(item: $compose) { request in
            MailComposeSheet(mode: request.mode)
        }
    }

    private var divider: some View {
        Rectangle().fill(DS.Palette.hairline).frame(width: DS.Stroke.hairline)
    }
}

// MARK: - États

private struct MailConnectCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Image(systemName: "envelope")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(DS.Palette.inkTertiary)
                Text("Connecte ton compte URCA")
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Palette.ink)
                Text("Ta messagerie étudiante (roundcube.univ-reims.fr) dans l'app : lecture, réponse, pièces jointes, dossiers. Le même identifiant ouvre aussi Moodle.")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            MoodleLoginForm()
        }
        .padding(DS.Space.xl)
        .frame(maxWidth: 560, alignment: .leading)
        .cardSurface()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MailFailureState: View {
    @Environment(MailService.self) private var mail
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label("Webmail indisponible", systemImage: "envelope.badge.shield.half.filled")
        } description: {
            Text(message)
        } actions: {
            HStack(spacing: DS.Space.xs) {
                Button("Réessayer") { Task { await mail.connect() } }
                    .buttonStyle(.tactile(.primary))
                Button("Ouvrir dans le navigateur") { NSWorkspace.shared.open(MailEndpoint.inbox) }
                    .buttonStyle(.tactile(.ghost))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Dossiers

private struct MailFolderColumn: View {
    @Environment(MailService.self) private var mail
    let onCompose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack {
                Text("Mails")
                    .font(DS.Typography.pageTitle)
                    .foregroundStyle(DS.Palette.ink)
                Spacer()
                Button {
                    Task { await mail.reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.icon)
                .help("Relever le courrier")
            }
            Button(action: onCompose) {
                Label("Nouveau message", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.tactile(.accent))
            .keyboardShortcut("n", modifiers: [.command, .option])
            .help("Nouveau message (⌥⌘N)")

            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    ForEach(mail.folders) { folder in
                        MailFolderRow(folder: folder)
                    }
                }
            }
            .scrollIndicators(.never)

            if let percent = mail.quotaPercent {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    HStack {
                        SectionLabel(text: "Espace utilisé")
                        Spacer()
                        Text("\(percent) %")
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(percent >= 90 ? DS.Palette.accent : DS.Palette.inkTertiary)
                    }
                    ProgressBar(progress: Double(percent) / 100, tint: percent >= 90 ? DS.Palette.accent : DS.Palette.ink, height: 4)
                }
                .help(mail.quotaText ?? "")
            }
        }
        .padding(DS.Space.md)
        .background(DS.Palette.sidebar.opacity(0.5))
    }
}

private struct MailFolderRow: View {
    @Environment(MailService.self) private var mail
    let folder: MailFolder
    @State private var isHovered = false
    @State private var isTargeted = false

    var body: some View {
        let isSelected = mail.mailbox == folder.id && mail.searchText.isEmpty
        let unread = mail.unread[folder.id] ?? 0
        Button {
            mail.select(mailbox: folder.id)
        } label: {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: folder.role.symbol)
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 18)
                    .foregroundStyle(isSelected ? DS.Palette.accent : DS.Palette.inkSecondary)
                Text(folder.name)
                    .font(isSelected ? DS.Typography.bodyEmphasis : DS.Typography.body)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: DS.Space.xxs)
                if unread > 0, folder.role != .trash, folder.role != .junk || isSelected {
                    CountBadge(count: unread, emphasized: folder.role == .inbox)
                }
            }
            .padding(.leading, DS.Space.xs + CGFloat(folder.depth) * DS.Space.sm)
            .padding(.trailing, DS.Space.xs)
            .frame(height: 32)
            .hoverRow(isSelected: isSelected || isTargeted, isHovered: $isHovered)
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                        .strokeBorder(DS.Palette.accent, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { ids, _ in
            let moved = mail.messages.filter { ids.contains($0.id) }
            guard !moved.isEmpty else { return false }
            Task { for summary in moved { await mail.move(summary, to: folder.id) } }
            return true
        } isTargeted: { isTargeted = $0 }
        .motion(DS.Motion.micro, value: isTargeted)
    }
}

// MARK: - Liste

private struct MailListColumn: View {
    @Environment(MailService.self) private var mail
    @Binding var compose: MailComposeRequest?
    @State private var query = ""
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(DS.Palette.hairline).frame(height: DS.Stroke.hairline)
            content
        }
        .background(DS.Palette.surface)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(mail.searchText.isEmpty ? (mail.currentFolder?.name ?? "Messages") : "Recherche")
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Palette.ink)
                Spacer()
                Text(mail.totalCount, format: .number)
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .frame(width: 18)
                TextField("Rechercher (objet, expéditeur…)", text: $query)
                    .textFieldStyle(.plain)
                    .font(DS.Typography.body)
                    .onSubmit { mail.search(query) }
                    .onChange(of: query) { _, value in mail.search(value) }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
            }
            .padding(.horizontal, DS.Space.sm)
            .frame(height: 32)
            .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceSunken)
        }
        .padding(DS.Space.md)
        .onChange(of: mail.mailbox) { _, _ in query = "" }
    }

    @ViewBuilder
    private var content: some View {
        if mail.messages.isEmpty {
            Group {
                if mail.isLoadingList {
                    ProgressView().controlSize(.small)
                } else {
                    ContentUnavailableView(mail.searchText.isEmpty ? "Dossier vide" : "Aucun résultat",
                                           systemImage: mail.searchText.isEmpty ? "tray" : "magnifyingglass")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: DS.Space.xxs) {
                        ForEach(mail.messages) { summary in
                            MailRow(summary: summary, compose: $compose)
                                .id(summary.id)
                                .onAppear {
                                    if summary.id == mail.messages.last?.id { Task { await mail.loadMore() } }
                                }
                        }
                        if mail.isLoadingMore {
                            ProgressView().controlSize(.small).padding(DS.Space.sm)
                        }
                    }
                    .padding(DS.Space.xs)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($listFocused)
                .onKeyPress(.downArrow) { step(1, proxy); return .handled }
                .onKeyPress(.upArrow) { step(-1, proxy); return .handled }
                .overlay(alignment: .top) {
                    if mail.isLoadingList {
                        ProgressView().controlSize(.mini).padding(DS.Space.xs)
                    }
                }
            }
        }
    }

    private func step(_ delta: Int, _ proxy: ScrollViewProxy) {
        let ids = mail.messages.map(\.id)
        guard !ids.isEmpty else { return }
        let current = mail.selectedID.flatMap { ids.firstIndex(of: $0) } ?? (delta > 0 ? -1 : ids.count)
        let next = min(max(current + delta, 0), ids.count - 1)
        mail.selectedID = ids[next]
        proxy.scrollTo(ids[next])
    }
}

private struct MailRow: View {
    @Environment(MailService.self) private var mail
    let summary: MailSummary
    @Binding var compose: MailComposeRequest?
    @State private var isHovered = false

    var body: some View {
        let isSelected = mail.selectedID == summary.id
        HStack(alignment: .top, spacing: DS.Space.xs) {
            Circle()
                .fill(summary.isSeen ? Color.clear : DS.Palette.accent)
                .frame(width: 8, height: 8)
                .padding(.top, DS.Space.xxs + 2)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                HStack(spacing: DS.Space.xs) {
                    Text(summary.peopleText)
                        .font(summary.isSeen ? DS.Typography.body : DS.Typography.bodyEmphasis)
                        .foregroundStyle(DS.Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: DS.Space.xxs)
                    if isHovered {
                        quickActions
                    } else {
                        Text(summary.dateText)
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .lineLimit(1)
                    }
                }
                HStack(spacing: DS.Space.xxs) {
                    if summary.isAnswered {
                        Image(systemName: "arrowshape.turn.up.left.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(DS.Palette.inkTertiary)
                    }
                    Text(summary.subject.isEmpty ? "(sans objet)" : summary.subject)
                        .font(DS.Typography.body)
                        .foregroundStyle(summary.isSeen ? DS.Palette.inkSecondary : DS.Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: DS.Space.xxs)
                    if summary.hasAttachment {
                        Image(systemName: "paperclip")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.Palette.inkTertiary)
                    }
                    if summary.isFlagged {
                        Image(systemName: "flag.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.Palette.accent)
                    }
                }
            }
        }
        .padding(.horizontal, DS.Space.xs)
        .padding(.vertical, DS.Space.xs)
        .hoverRow(isSelected: isSelected, isHovered: $isHovered)
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                    .strokeBorder(DS.Palette.strokeStrong, lineWidth: DS.Stroke.hairline)
            }
        }
        .onTapGesture { mail.selectedID = summary.id }
        .draggable(summary.id)
        .contextMenu { MailActionsMenu(summary: summary, compose: $compose) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var quickActions: some View {
        HStack(spacing: DS.Space.xxs) {
            Button { Task { await mail.toggleSeen(summary) } } label: {
                Image(systemName: summary.isSeen ? "envelope.badge" : "envelope.open")
            }
            .help(summary.isSeen ? "Marquer comme non lu" : "Marquer comme lu")
            Button { Task { await mail.toggleFlag(summary) } } label: {
                Image(systemName: summary.isFlagged ? "flag.slash" : "flag")
            }
            .help(summary.isFlagged ? "Retirer le drapeau" : "Signaler")
            Button { Task { await mail.delete(summary) } } label: {
                Image(systemName: "trash")
            }
            .help("Supprimer")
        }
        .buttonStyle(IconButtonStyle(diameter: 20))
        .transition(.opacity)
    }
}

/// Actions d'un message (menu contextuel et menu « Plus » du lecteur).
private struct MailActionsMenu: View {
    @Environment(MailService.self) private var mail
    let summary: MailSummary
    @Binding var compose: MailComposeRequest?

    var body: some View {
        if summary.mailbox == mail.draftsID {
            Button("Modifier le brouillon") { compose = MailComposeRequest(mode: .draft(uid: summary.uid, mailbox: summary.mailbox)) }
            Divider()
        }
        Button("Répondre") { compose = MailComposeRequest(mode: .reply(uid: summary.uid, mailbox: summary.mailbox)) }
        Button("Répondre à tous") { compose = MailComposeRequest(mode: .replyAll(uid: summary.uid, mailbox: summary.mailbox)) }
        Button("Transférer") { compose = MailComposeRequest(mode: .forward(uid: summary.uid, mailbox: summary.mailbox)) }
        Divider()
        Button(summary.isSeen ? "Marquer comme non lu" : "Marquer comme lu") { Task { await mail.toggleSeen(summary) } }
        Button(summary.isFlagged ? "Retirer le drapeau" : "Signaler") { Task { await mail.toggleFlag(summary) } }
        Menu("Déplacer vers") {
            ForEach(mail.folders.filter { $0.id != summary.mailbox }) { folder in
                Button(folder.name) { Task { await mail.move(summary, to: folder.id) } }
            }
        }
        if let junk = mail.junkID, summary.mailbox != junk {
            Button("Indésirable") { Task { await mail.move(summary, to: junk) } }
        }
        Divider()
        Button("Supprimer", role: .destructive) { Task { await mail.delete(summary) } }
    }
}

// MARK: - Lecture

private struct MailReaderPane: View {
    @Environment(MailService.self) private var mail
    @Binding var compose: MailComposeRequest?

    var body: some View {
        if let summary = mail.selectedSummary {
            if let message = mail.openMessage, message.uid == summary.uid, message.mailbox == summary.mailbox {
                MailReader(summary: summary, message: message, compose: $compose)
            } else if let error = mail.messageError {
                ContentUnavailableView("Message illisible", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ContentUnavailableView {
                Label("Aucun message sélectionné", systemImage: "envelope")
            } description: {
                Text("Choisis un message dans la liste, ou écris-en un nouveau.")
            } actions: {
                Button("Nouveau message") { compose = MailComposeRequest(mode: .new()) }
                    .buttonStyle(.tactile(.secondary))
            }
        }
    }
}

private struct MailReader: View {
    @Environment(MailService.self) private var mail
    let summary: MailSummary
    let message: MailMessage
    @Binding var compose: MailComposeRequest?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: DS.Space.md) {
                toolbar
                Text(message.subject.isEmpty ? "(sans objet)" : message.subject)
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Palette.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                headers
                if message.hasBlockedRemoteContent {
                    HStack(spacing: DS.Space.xs) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .foregroundStyle(DS.Palette.inkSecondary)
                        Text("Les images distantes sont bloquées pour protéger ta vie privée.")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.inkSecondary)
                        Spacer()
                        Button("Afficher les images") { mail.loadRemoteContent() }
                            .buttonStyle(.tactile(.secondary, size: .small))
                    }
                    .padding(.horizontal, DS.Space.sm)
                    .padding(.vertical, DS.Space.xs)
                    .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceSunken)
                }
                if !message.attachments.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: DS.Space.xs) {
                            ForEach(message.attachments) { attachment in
                                MailAttachmentChip(attachment: attachment, message: message)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
            .padding(DS.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)

            MailBodyView(html: message.bodyHTML, allowRemote: message.isSafe) { address in
                compose = MailComposeRequest(mode: .new(to: address))
            }
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .strokeBorder(DS.Palette.hairline, lineWidth: DS.Stroke.hairline))
            .padding([.horizontal, .bottom], DS.Space.xl)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Libellés complets si la place le permet, icônes seules sinon (jamais de débordement).
    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            toolbarContent(compact: false)
            toolbarContent(compact: true)
        }
    }

    private func toolbarContent(compact: Bool) -> some View {
        HStack(spacing: DS.Space.xs) {
            if summary.mailbox == mail.draftsID {
                Button {
                    compose = MailComposeRequest(mode: .draft(uid: summary.uid, mailbox: summary.mailbox))
                } label: {
                    ToolbarLabel(title: "Modifier", symbol: "pencil", compact: compact)
                }
                .buttonStyle(.tactile(.primary, size: .small))
            }
            Button {
                compose = MailComposeRequest(mode: .reply(uid: summary.uid, mailbox: summary.mailbox))
            } label: {
                ToolbarLabel(title: "Répondre", symbol: "arrowshape.turn.up.left", compact: compact)
            }
            .buttonStyle(.tactile(.secondary, size: .small))
            .keyboardShortcut("r", modifiers: .command)
            .help("Répondre (⌘R)")
            Button {
                compose = MailComposeRequest(mode: .replyAll(uid: summary.uid, mailbox: summary.mailbox))
            } label: {
                ToolbarLabel(title: "Tous", symbol: "arrowshape.turn.up.left.2", compact: compact)
            }
            .buttonStyle(.tactile(.secondary, size: .small))
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .help("Répondre à tous (⇧⌘R)")
            Button {
                compose = MailComposeRequest(mode: .forward(uid: summary.uid, mailbox: summary.mailbox))
            } label: {
                ToolbarLabel(title: "Transférer", symbol: "arrowshape.turn.up.right", compact: compact)
            }
            .buttonStyle(.tactile(.secondary, size: .small))
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .help("Transférer (⇧⌘F)")
            Spacer()
            Button { Task { await mail.toggleSeen(summary) } } label: {
                Image(systemName: summary.isSeen ? "envelope.badge" : "envelope.open")
            }
            .buttonStyle(.icon)
            .keyboardShortcut("u", modifiers: [.command, .shift])
            .help(summary.isSeen ? "Marquer comme non lu (⇧⌘U)" : "Marquer comme lu (⇧⌘U)")
            Button { Task { await mail.toggleFlag(summary) } } label: {
                Image(systemName: summary.isFlagged ? "flag.fill" : "flag")
            }
            .buttonStyle(.icon)
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .help("Signaler (⇧⌘L)")
            if let archive = mail.archiveID, summary.mailbox != archive {
                Button { Task { await mail.move(summary, to: archive) } } label: {
                    Image(systemName: "archivebox")
                }
                .buttonStyle(.icon)
                .help("Archiver")
            }
            Menu {
                MailActionsMenu(summary: summary, compose: $compose)
            } label: {
                Image(systemName: "folder")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28, height: 28)
            .help("Déplacer, autres actions")
            Button { Task { await mail.delete(summary) } } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.icon)
            .keyboardShortcut(.delete, modifiers: .command)
            .help("Supprimer (⌘⌫)")
        }
    }

    private var headers: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                ForEach(message.from, id: \.self) { address in
                    Text(address.display)
                        .font(DS.Typography.bodyEmphasis)
                        .foregroundStyle(DS.Palette.ink)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if !address.name.isEmpty {
                        Text(address.email)
                            .font(DS.Typography.codeSmall)
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: DS.Space.xs)
                Text(message.dateText)
                    .lineLimit(1)
                    .fixedSize()
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
            .textSelection(.enabled)
            addressLine("À", message.to)
            addressLine("Cc", message.cc)
        }
    }

    @ViewBuilder
    private func addressLine(_ label: String, _ addresses: [MailAddress]) -> some View {
        if !addresses.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                Text(label)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .frame(width: 20, alignment: .leading)
                Text(addresses.map(\.display).joined(separator: ", "))
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkSecondary)
                    .lineLimit(2)
                    .help(addresses.map(\.formatted).joined(separator: ", "))
            }
            .textSelection(.enabled)
        }
    }
}

private struct MailAttachmentChip: View {
    @Environment(MailService.self) private var mail
    let attachment: MailAttachment
    let message: MailMessage
    @State private var isHovered = false

    var body: some View {
        let busy = mail.busyAttachments.contains(attachment.id)
        HStack(spacing: DS.Space.xs) {
            if busy {
                ProgressView().controlSize(.mini).frame(width: 18)
            } else {
                Image(systemName: Self.symbol(for: attachment.name))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(DS.Palette.inkSecondary)
                    .frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(attachment.name)
                    .font(DS.Typography.bodyEmphasis)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                if !attachment.sizeText.isEmpty {
                    Text(attachment.sizeText)
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
            }
            if isHovered {
                Button {
                    Task { await mail.download(attachment, of: message, open: false) }
                } label: {
                    Image(systemName: "arrow.down.to.line")
                }
                .buttonStyle(IconButtonStyle(diameter: 20))
                .help("Enregistrer dans Téléchargements")
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 40)
        .frame(maxWidth: 260)
        .cardSurface(radius: DS.Radius.field, fill: isHovered ? DS.Palette.surfaceRaised : DS.Palette.surface)
        .contentShape(RoundedRectangle(cornerRadius: DS.Radius.field))
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
        .onTapGesture { Task { await mail.download(attachment, of: message, open: true) } }
        .help("Ouvrir « \(attachment.name) »")
        .disabled(busy)
    }

    static func symbol(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": "doc.richtext"
        case "png", "jpg", "jpeg", "gif", "heic", "webp": "photo"
        case "zip", "tar", "gz", "7z": "doc.zipper"
        case "c", "cpp", "h", "cu", "py", "f90", "sh", "txt", "md": "chevron.left.forwardslash.chevron.right"
        default: "doc"
        }
    }
}

/// Bouton de la barre du lecteur : icône + libellé, ou icône seule quand la colonne est étroite.
private struct ToolbarLabel: View {
    let title: String
    let symbol: String
    let compact: Bool

    var body: some View {
        if compact {
            Image(systemName: symbol)
                .frame(width: 18)
                .accessibilityLabel(title)
        } else {
            Label(title, systemImage: symbol)
        }
    }
}
