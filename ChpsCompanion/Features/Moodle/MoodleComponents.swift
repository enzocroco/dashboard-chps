import SwiftUI

/// Connexion au CAS de l'URCA : identifiant + mot de passe, testés avant d'être enregistrés dans le trousseau.
struct MoodleLoginForm: View {
    @Environment(MoodleService.self) private var moodle
    var compact = false

    @State private var username = ""
    @State private var password = ""
    @FocusState private var focus: Field?

    private enum Field { case username, password }

    private var canSubmit: Bool {
        !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty && moodle.status != .connecting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.sm) {
                field(symbol: "person", isFocused: focus == .username) {
                    TextField("Identifiant URCA", text: $username)
                        .textContentType(.username)
                        .focused($focus, equals: .username)
                        .onSubmit { focus = .password }
                }
                field(symbol: "key", isFocused: focus == .password) {
                    SecureField("Mot de passe", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .onSubmit(submit)
                }
            }
            HStack(spacing: DS.Space.sm) {
                Button(action: submit) {
                    if moodle.status == .connecting {
                        HStack(spacing: DS.Space.xs) {
                            ProgressView().controlSize(.small)
                            Text("Connexion au CAS…")
                        }
                    } else {
                        Label("Se connecter", systemImage: "arrow.right.circle")
                    }
                }
                .buttonStyle(.tactile(.primary, size: compact ? .small : .regular))
                .disabled(!canSubmit)
                .keyboardShortcut(.defaultAction)

                if case .failed(let message) = moodle.status {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(TightLabelStyle())
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.accent)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(message)
                        .transition(.opacity)
                }
            }
            .motion(DS.Motion.micro, value: moodle.status)
            Text("Le mot de passe est gardé dans le trousseau macOS et n'est envoyé qu'à cas.univ-reims.fr. La double authentification n'est pas prise en charge.")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            if username.isEmpty { username = moodle.username ?? "" }
        }
    }

    private func field<Content: View>(symbol: String, isFocused: Bool, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(DS.Palette.inkTertiary)
                .frame(width: 18)
            content()
                .textFieldStyle(.plain)
                .font(DS.Typography.body)
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 32)
        .frame(maxWidth: .infinity)
        .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceRaised,
                     stroke: isFocused ? DS.Palette.strokeStrong : DS.Palette.hairline)
        .motion(DS.Motion.micro, value: isFocused)
    }

    private func submit() {
        guard canSubmit else { return }
        let password = password
        Task {
            if await moodle.connect(username: username, password: password) {
                self.password = ""
            }
        }
    }
}

/// « Connecté · actualisé il y a 3 min », chargement, ou erreur.
struct MoodleStatusLine: View {
    @Environment(MoodleService.self) private var moodle

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            if moodle.isRefreshing {
                ProgressView().controlSize(.mini)
                Text("Actualisation…")
            } else if case .failed(let message) = moodle.status {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.Palette.accent)
                Text(message).lineLimit(1).foregroundStyle(DS.Palette.accent).help(message)
            } else if let error = moodle.lastError {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(DS.Palette.accent)
                Text(error).lineLimit(1).help(error)
            } else if let username = moodle.username {
                Image(systemName: "checkmark.circle")
                if let last = moodle.lastRefresh {
                    Text("\(username) · actualisé \(last.formatted(.relative(presentation: .named).locale(DS.locale)))")
                } else {
                    Text("Connecté en tant que \(username)")
                }
            } else {
                Image(systemName: "person.crop.circle.badge.questionmark")
                Text("Moodle non connecté")
            }
        }
        .font(DS.Typography.caption)
        .foregroundStyle(DS.Palette.inkTertiary)
        .symbolRenderingMode(.hierarchical)
    }
}

/// Échéance en clair, avec la précision « minuit = la veille au soir ».
struct MoodleDueText: View {
    let deadline: MoodleDeadline

    var body: some View {
        VStack(alignment: .trailing, spacing: DS.Space.xxs) {
            Text(DateText.dayMonthTime(deadline.dueDate))
                .font(DS.Typography.body)
                .monospacedDigit()
                .foregroundStyle(DS.Palette.ink)
            Text(deadline.isMidnight && !deadline.isOverdue
                 ? "minuit · la veille au soir"
                 : RelativeDue.text(for: deadline.dueDate))
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(deadline.isOverdue || deadline.dueDate.timeIntervalSinceNow < 48 * 3600
                                 ? DS.Palette.accent : DS.Palette.inkTertiary)
        }
        .help(deadline.isMidnight ? "À 00:00 : à rendre au plus tard la veille au soir." : "")
    }
}
