import SwiftUI

/// Réglages (⌘,) : connexion Google Calendar, calendriers, emploi du temps ADE, préférences des devoirs.
struct SettingsView: View {
    @Environment(CalendarSyncEngine.self) private var sync

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.lg) {
                VaultSection()
                MoodleSettingsSection()
                GoogleSection()
                ICSSection()
                AssignmentDefaultsSection()
            }
            .padding(DS.Space.xl)
        }
        .frame(width: 560, height: 720)
        .background(DS.Palette.canvas)
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(title).font(DS.Typography.cardTitle).foregroundStyle(DS.Palette.ink)
                Text(subtitle)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .padding(DS.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

// MARK: - Obsidian

private struct VaultSection: View {
    @Environment(VaultService.self) private var vault
    @Environment(FileLibrary.self) private var files

    var body: some View {
        @Bindable var vault = vault

        SettingsCard(title: "Vault Obsidian",
                     subtitle: "Lecture et écriture des notes, surveillance en temps réel des modifications faites dans Obsidian. L'accès au dossier est mémorisé entre deux lancements.") {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                HStack(spacing: DS.Space.sm) {
                    Image(systemName: vault.isConnected ? "checkmark.circle.fill" : "folder.badge.questionmark")
                        .foregroundStyle(vault.isConnected ? DS.Palette.success : DS.Palette.inkTertiary)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vault.isConnected ? vault.vaultName : "Aucun Vault connecté")
                            .font(DS.Typography.bodyEmphasis)
                            .foregroundStyle(DS.Palette.ink)
                        if let url = vault.vaultURL {
                            Text(url.path)
                                .font(DS.Typography.codeSmall)
                                .foregroundStyle(DS.Palette.inkTertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("\(vault.notes.count) notes indexées")
                                .font(DS.Typography.caption)
                                .monospacedDigit()
                                .foregroundStyle(DS.Palette.inkTertiary)
                        }
                    }
                    Spacer()
                    Button(vault.isConnected ? "Changer…" : "Choisir le Vault…") {
                        Task {
                            await vault.chooseVault()
                            await files.reconcile()
                        }
                    }
                    .buttonStyle(.tactile(vault.isConnected ? .secondary : .primary, size: .small))
                    if vault.isConnected {
                        Button("Déconnecter") { vault.disconnect() }
                            .buttonStyle(.tactile(.ghost, size: .small))
                    }
                }
                if let error = vault.lastError {
                    Text(error)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.accent)
                }
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    SectionLabel(text: "Dossier des fichiers importés (dans le Vault)")
                    TextField("Attachments/CHPS", text: $vault.attachmentsFolder)
                        .textFieldStyle(.plain)
                        .font(DS.Typography.code)
                        .padding(.horizontal, DS.Space.sm)
                        .frame(height: 32)
                        .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceRaised)
                    Text("Chaque UE y a son sous-dossier (ex. Attachments/CHPS/CHPS-701). Un PDF déposé là depuis Obsidian ou le Finder apparaît dans la fiche.")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Moodle

private struct MoodleSettingsSection: View {
    @Environment(MoodleService.self) private var moodle

    var body: some View {
        @Bindable var moodle = moodle

        SettingsCard(title: "Moodle URCA",
                     subtitle: "Connexion CAS à cours.univ-reims.fr : échéances importées en devoirs, supports de cours, notes et dépôt des rendus. Intégration native du serveur MCP urca-moodle-mcp.") {
            VStack(alignment: .leading, spacing: DS.Space.md) {
                if let username = moodle.username {
                    HStack(spacing: DS.Space.sm) {
                        Image(systemName: moodle.status == .connected ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(moodle.status == .connected ? DS.Palette.success : DS.Palette.accent)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(username)
                                .font(DS.Typography.code)
                                .foregroundStyle(DS.Palette.ink)
                            MoodleStatusLine()
                        }
                        Spacer()
                        Button("Actualiser") { Task { await moodle.refresh() } }
                            .buttonStyle(.tactile(.secondary, size: .small))
                            .disabled(moodle.isRefreshing)
                        Button("Déconnecter") { Task { await moodle.disconnect() } }
                            .buttonStyle(.tactile(.ghost, size: .small))
                    }
                    if case .failed = moodle.status {
                        Divider().overlay(DS.Palette.hairline)
                        SectionLabel(text: "Mettre à jour les identifiants")
                        MoodleLoginForm(compact: true)
                    }
                } else {
                    MoodleLoginForm(compact: true)
                }

                Toggle("Importer automatiquement les échéances des cours rattachés à une UE", isOn: $moodle.autoImport)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(DS.Typography.body)
                    .onChange(of: moodle.autoImport) { _, isOn in
                        if isOn { moodle.importDeadlines() }
                    }
                Text("Les devoirs importés suivent la préférence Google Calendar ci-dessous. Un devoir importé puis supprimé n'est pas recréé.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Google

private struct GoogleSection: View {
    @Environment(CalendarSyncEngine.self) private var sync

    var body: some View {
        @Bindable var sync = sync

        SettingsCard(title: "Google Calendar",
                     subtitle: "Les devoirs datés sont envoyés vers le calendrier cible, avec la couleur de l'UE et un rappel. Les calendriers cochés sont importés dans la vue Calendrier.") {
            if sync.isSignedIn {
                connected
            } else {
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        SectionLabel(text: "Identifiant client OAuth (type iOS)")
                        TextField("123456-abc.apps.googleusercontent.com", text: $sync.clientID)
                            .textFieldStyle(.plain)
                            .font(DS.Typography.code)
                            .padding(.horizontal, DS.Space.sm)
                            .frame(height: 32)
                            .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceRaised,
                                         stroke: sync.clientID.isEmpty || GoogleOAuthConfig.isValid(clientID: sync.clientID)
                                             ? DS.Palette.hairline : DS.Palette.accent)
                        Text("Google Cloud Console → API Calendar activée → Identifiants → ID client OAuth de type « iOS ». Aucun secret n'est nécessaire (PKCE).")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button {
                            Task { await sync.connect() }
                        } label: {
                            if sync.isConnecting {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Se connecter à Google", systemImage: "person.crop.circle.badge.checkmark")
                            }
                        }
                        .buttonStyle(.tactile(.primary))
                        .disabled(!GoogleOAuthConfig.isValid(clientID: sync.clientID) || sync.isConnecting)
                        Spacer()
                        SyncStatusLine()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var connected: some View {
        @Bindable var sync = sync

        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack {
                SyncStatusLine()
                Spacer()
                Button("Synchroniser") { Task { await sync.syncNow() } }
                    .buttonStyle(.tactile(.secondary, size: .small))
                    .disabled(sync.status == .syncing)
                Button("Déconnecter") { Task { await sync.disconnect() } }
                    .buttonStyle(.tactile(.ghost, size: .small))
            }

            VStack(alignment: .leading, spacing: DS.Space.xs) {
                SectionLabel(text: "Calendrier cible des devoirs")
                HStack {
                    Picker("Calendrier cible", selection: $sync.targetCalendarID) {
                        Text("Aucun").tag(String?.none)
                        ForEach(sync.calendars.filter(\.isWritable)) { calendar in
                            Text(calendar.summary).tag(Optional(calendar.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 280)
                    Spacer()
                    if !sync.calendars.contains(where: { $0.summary == "Master CHPS" }) {
                        Button("Créer « Master CHPS »") { Task { await sync.createDedicatedCalendar() } }
                            .buttonStyle(.tactile(.secondary, size: .small))
                    }
                }
            }

            VStack(alignment: .leading, spacing: DS.Space.xs) {
                SectionLabel(text: "Calendriers à importer")
                VStack(spacing: 0) {
                    ForEach(sync.calendars) { calendar in
                        Toggle(isOn: Binding(
                            get: { sync.importedCalendarIDs.contains(calendar.id) },
                            set: { isOn in
                                if isOn { sync.importedCalendarIDs.insert(calendar.id) } else { sync.importedCalendarIDs.remove(calendar.id) }
                                sync.requestSync()
                            }
                        )) {
                            HStack(spacing: DS.Space.xs) {
                                Text(calendar.summary).font(DS.Typography.body).foregroundStyle(DS.Palette.ink)
                                if calendar.primary == true { Tag(text: "Principal") }
                                if calendar.id == sync.targetCalendarID { Tag(text: "Cible des devoirs", tone: .accent) }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .frame(height: 32)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Text("Les échéances créées par l'app ne sont pas réimportées (pas de doublon).")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
        }
    }
}

// MARK: - ADE

private struct ICSSection: View {
    @Environment(CalendarSyncEngine.self) private var sync
    @State private var draft = ""

    var body: some View {
        SettingsCard(title: "Emploi du temps ADE (iCal)",
                     subtitle: "Dans ADE : Export → Exporter l'agenda → copie le lien .ics. Les cours sont rattachés aux UE par code, intitulé ou mots-clés (fiche UE).") {
            HStack(spacing: DS.Space.sm) {
                TextField("https://… ou webcal://…", text: $draft)
                    .textFieldStyle(.plain)
                    .font(DS.Typography.code)
                    .padding(.horizontal, DS.Space.sm)
                    .frame(height: 32)
                    .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceRaised)
                    .onSubmit(apply)
                Button(draft == sync.icsURL && !draft.isEmpty ? "Actualiser" : "Enregistrer", action: apply)
                    .buttonStyle(.tactile(.secondary, size: .small))
                if !sync.icsURL.isEmpty {
                    Button {
                        draft = ""
                        apply()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.icon)
                    .help("Retirer l'emploi du temps")
                }
            }
        }
        .onAppear { draft = sync.icsURL }
    }

    private func apply() {
        sync.icsURL = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { await sync.syncNow() }
    }
}

// MARK: - Devoirs

private struct AssignmentDefaultsSection: View {
    @Environment(CalendarSyncEngine.self) private var sync

    var body: some View {
        @Bindable var sync = sync

        SettingsCard(title: "Nouveaux devoirs", subtitle: "Valeurs proposées à la création (⌘N).") {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                Toggle("Ajouter à Google Calendar par défaut", isOn: $sync.syncByDefault)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(DS.Typography.body)
                HStack {
                    Text("Rappel par défaut").font(DS.Typography.body).foregroundStyle(DS.Palette.ink)
                    Spacer()
                    Picker("Rappel par défaut", selection: $sync.defaultReminderMinutes) {
                        Text("Aucun").tag(0)
                        Text("1 h avant").tag(60)
                        Text("3 h avant").tag(180)
                        Text("1 jour avant").tag(1440)
                        Text("2 jours avant").tag(2880)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }
}
