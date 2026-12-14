import AppKit
import SwiftData
import SwiftUI

/// Section Moodle (⌘6) : échéances, notifications et cours de cours.univ-reims.fr.
struct MoodleView: View {
    @Environment(MoodleService.self) private var moodle
    @Environment(FileLibrary.self) private var library
    @Query(sort: \Course.code) private var courses: [Course]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                header
                if moodle.isConnected {
                    HStack(alignment: .top, spacing: DS.Space.md) {
                        MoodleDeadlinesCard(courses: courses)
                            .frame(maxWidth: .infinity)
                            .layoutPriority(1)
                        MoodleNotificationsCard()
                            .frame(width: 344)
                    }
                    MoodleCoursesCard(courses: courses)
                } else {
                    MoodleConnectCard()
                }
            }
            .padding(DS.Space.xxl)
            .frame(maxWidth: 1280, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .bottom) {
            if let message = library.lastImportMessage {
                ImportToast(message: message) { library.clearMessage() }
                    .padding(.bottom, DS.Space.xl)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .motion(DS.Motion.panel, value: library.lastImportMessage)
        .motion(DS.Motion.panel, value: moodle.isConnected)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text("Moodle")
                    .font(DS.Typography.pageTitle)
                    .foregroundStyle(DS.Palette.ink)
                MoodleStatusLine()
            }
            Spacer()
            Button {
                NSWorkspace.shared.open(MoodleClient.moodleURL("/my/"))
            } label: {
                Label("Ouvrir cours.univ-reims.fr", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.tactile(.ghost))
            if moodle.isConnected {
                Button {
                    Task { await moodle.refresh() }
                } label: {
                    Label("Actualiser", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.tactile(.secondary))
                .disabled(moodle.isRefreshing)
                .keyboardShortcut("r", modifiers: .command)
                .help("Actualiser (⌘R)")
            }
        }
    }
}

// MARK: - Connexion

private struct MoodleConnectCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Image(systemName: "graduationcap")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(DS.Palette.inkTertiary)
                Text("Connecte ton compte URCA")
                    .font(DS.Typography.title)
                    .foregroundStyle(DS.Palette.ink)
                Text("Les échéances Moodle deviennent des devoirs (et des événements Google Calendar), les supports de cours rejoignent les fichiers de chaque UE, et tu peux déposer un rendu sans quitter l'app.")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            MoodleLoginForm()
        }
        .padding(DS.Space.xl)
        .frame(maxWidth: 560, alignment: .leading)
        .cardSurface()
        .frame(maxWidth: .infinity, minHeight: 360)
    }
}

// MARK: - Échéances

private struct MoodleDeadlinesCard: View {
    @Environment(MoodleService.self) private var moodle
    let courses: [Course]

    private var groups: [(title: String, items: [MoodleDeadline], isAlert: Bool)] {
        let now = Date.now
        let week = now.addingTimeInterval(7 * 86_400)
        return [
            ("En retard", moodle.deadlines.filter { $0.dueDate < now }, true),
            ("7 prochains jours", moodle.deadlines.filter { $0.dueDate >= now && $0.dueDate < week }, false),
            ("Plus tard", moodle.deadlines.filter { $0.dueDate >= week }, false),
        ].filter { !$0.items.isEmpty }
    }

    var body: some View {
        DashboardCard(title: "Échéances", subtitle: "14 derniers jours et 60 prochains, d'après Moodle") {
            CountBadge(count: moodle.deadlines.filter { !$0.isOverdue }.count,
                       emphasized: moodle.deadlines.contains(where: \.isOverdue))
        } content: {
            VStack(alignment: .leading, spacing: DS.Space.md) {
                if moodle.deadlines.isEmpty {
                    Text(moodle.lastRefresh == nil ? "Chargement des échéances…" : "Aucune échéance sur la période.")
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
                ForEach(groups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        HStack(spacing: DS.Space.xs) {
                            SectionLabel(text: group.title)
                                .foregroundStyle(group.isAlert ? DS.Palette.accent : DS.Palette.inkTertiary)
                            CountBadge(count: group.items.count, emphasized: group.isAlert)
                        }
                        .padding(.horizontal, DS.Space.sm)
                        ForEach(group.items) { deadline in
                            MoodleDeadlineRow(deadline: deadline, courses: courses)
                        }
                    }
                }
                undatedSection
                if !moodle.autoImport {
                    Text("Import automatique désactivé (Réglages → Moodle) : utilise « Importer » sur chaque échéance.")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
            }
            .motion(DS.Motion.panel, value: moodle.deadlines)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var undatedSection: some View {
        if moodle.isLoadingUndated || !moodle.undated.isEmpty {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                HStack(spacing: DS.Space.xs) {
                    SectionLabel(text: "Non rendus, sans date dans Moodle")
                    if moodle.isLoadingUndated {
                        ProgressView().controlSize(.mini)
                    } else {
                        CountBadge(count: moodle.undated.count)
                    }
                }
                .padding(.horizontal, DS.Space.sm)
                .help("Devoirs non rendus auxquels Moodle n'associe aucune date : la date est parfois écrite dans le titre.")
                ForEach(moodle.undated) { item in
                    MoodleUndatedRow(item: item)
                }
            }
        }
    }
}

private struct MoodleDeadlineRow: View {
    @Environment(MoodleService.self) private var moodle
    @Environment(AppRouter.self) private var router
    @Query(filter: #Predicate<Assignment> { $0.moodleKey != nil }) private var imported: [Assignment]
    let deadline: MoodleDeadline
    let courses: [Course]

    @State private var isHovered = false

    private var assignment: Assignment? { imported.first { $0.moodleKey == deadline.key } }
    private var linkedCourse: Course? { moodle.linkedCourse(for: deadline.courseID, in: courses) }

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: MoodleModule.symbol(for: deadline.module))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(DS.Palette.inkSecondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(deadline.name)
                    .font(DS.Typography.bodyEmphasis)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                HStack(spacing: DS.Space.xs) {
                    if let linkedCourse {
                        CourseCodeLabel(code: linkedCourse.code, tint: linkedCourse.tint)
                    }
                    Text(deadline.courseName)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(deadline.actionName.map { "\(deadline.name) — \($0)" } ?? deadline.name)

            if isHovered {
                HStack(spacing: DS.Space.xxs) {
                    if deadline.isAssignment, let url = deadline.url {
                        Button {
                            router.submitToMoodle(link: url.absoluteString, title: deadline.name)
                        } label: {
                            Image(systemName: "tray.and.arrow.up")
                        }
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .help("Déposer des fichiers sur Moodle…")
                    }
                    if let url = deadline.url {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                        }
                        .buttonStyle(IconButtonStyle(diameter: 24))
                        .help("Ouvrir dans Moodle")
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            importState
                .frame(width: 112, alignment: .trailing)
            MoodleDueText(deadline: deadline)
                .frame(width: 136, alignment: .trailing)
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 52)
        .hoverRow(isHovered: $isHovered)
        .contextMenu {
            if let url = deadline.url {
                Button("Ouvrir dans Moodle") { NSWorkspace.shared.open(url) }
            }
            if deadline.isAssignment, let url = deadline.url {
                Button("Déposer des fichiers…") { router.submitToMoodle(link: url.absoluteString, title: deadline.name) }
            }
            if let assignment {
                Button("Modifier le devoir…") { router.editAssignment(assignment) }
            }
        }
    }

    @ViewBuilder
    private var importState: some View {
        if let assignment {
            Button {
                router.editAssignment(assignment)
            } label: {
                Tag(text: assignment.isSubmitted ? "Rendu" : "Dans Devoirs", tone: .success)
            }
            .buttonStyle(.plain)
            .help("Devoir \(assignment.course?.code ?? "") — cliquer pour modifier")
        } else if let linkedCourse {
            Button("Importer") { moodle.importDeadline(deadline, into: linkedCourse) }
                .buttonStyle(.tactile(.secondary, size: .small))
                .help("Créer le devoir dans \(linkedCourse.code)")
        } else if let courseID = deadline.courseID, !courses.isEmpty {
            Menu {
                Section("Rattacher ce cours Moodle à…") {
                    ForEach(courses) { course in
                        Button("\(course.code) — \(course.title)") {
                            moodle.link(courseID, to: course)
                            moodle.importDeadline(deadline, into: course)
                        }
                    }
                }
            } label: {
                Text("Rattacher…")
            }
            .menuStyle(.button)
            .buttonStyle(.tactile(.ghost, size: .small))
            .fixedSize()
            .help("Ce cours Moodle n'est rattaché à aucune UE")
        }
    }
}

private struct MoodleUndatedRow: View {
    @Environment(AppRouter.self) private var router
    let item: MoodleUndatedAssignment
    @State private var isHovered = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(item.url)
        } label: {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: item.needsCheck ? "questionmark.circle" : "calendar.badge.exclamationmark")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(DS.Palette.inkSecondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(item.name)
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.ink)
                        .lineLimit(1)
                    Text(item.needsCheck ? "\(item.courseName) · page illisible, à vérifier" : item.courseName)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: DS.Space.xs)
                if isHovered {
                    Button {
                        router.submitToMoodle(link: item.url.absoluteString, title: item.name)
                    } label: {
                        Image(systemName: "tray.and.arrow.up")
                    }
                    .buttonStyle(IconButtonStyle(diameter: 24))
                    .help("Déposer des fichiers sur Moodle…")
                    Image(systemName: "arrow.up.right.square")
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .frame(width: 18)
                }
            }
            .padding(.horizontal, DS.Space.sm)
            .frame(height: 44)
            .hoverRow(isHovered: $isHovered)
        }
        .buttonStyle(.plain)
        .help("Ouvrir dans Moodle")
    }
}

// MARK: - Notifications

private struct MoodleNotificationsCard: View {
    @Environment(MoodleService.self) private var moodle

    var body: some View {
        DashboardCard(title: "Notifications", subtitle: "Annonces, forums et rappels") {
            CountBadge(count: moodle.unreadCount, emphasized: moodle.unreadCount > 0)
        } content: {
            if moodle.notifications.isEmpty {
                Text(moodle.lastRefresh == nil ? "Chargement…" : "Aucune notification.")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkTertiary)
            } else {
                VStack(spacing: DS.Space.xxs) {
                    ForEach(moodle.notifications.prefix(10)) { notification in
                        MoodleNotificationRow(notification: notification)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MoodleNotificationRow: View {
    let notification: MoodleNotification
    @State private var isHovered = false

    var body: some View {
        Button {
            if let url = notification.url { NSWorkspace.shared.open(url) }
        } label: {
            HStack(alignment: .top, spacing: DS.Space.sm) {
                Circle()
                    .fill(notification.isRead ? Color.clear : DS.Palette.accent)
                    .frame(width: 8, height: 8)
                    .padding(.top, DS.Space.xxs)
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(notification.subject)
                        .font(notification.isRead ? DS.Typography.body : DS.Typography.bodyEmphasis)
                        .foregroundStyle(DS.Palette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(notification.date.formatted(.relative(presentation: .named).locale(DS.locale)))
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
                Spacer(minLength: 0)
                if isHovered && notification.url != nil {
                    Image(systemName: "arrow.up.right.square")
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .frame(width: 18)
                }
            }
            .padding(.horizontal, DS.Space.sm)
            .padding(.vertical, DS.Space.xs)
            .hoverRow(isHovered: $isHovered)
        }
        .buttonStyle(.plain)
        .help(notification.body.isEmpty ? notification.subject : notification.body)
    }
}

// MARK: - Cours

private struct MoodleCoursesCard: View {
    @Environment(MoodleService.self) private var moodle
    let courses: [Course]
    @State private var query = ""

    private var visible: [MoodleCourse] {
        let needle = MoodleText.fold(query.trimmingCharacters(in: .whitespaces))
        let linked = Set(courses.compactMap(\.moodleCourseID))
        return moodle.courses
            .filter { needle.isEmpty || $0.searchKey.contains(needle) }
            .sorted { lhs, rhs in
                let left = linked.contains(lhs.id), right = linked.contains(rhs.id)
                if left != right { return left }
                return lhs.fullName.localizedCaseInsensitiveCompare(rhs.fullName) == .orderedAscending
            }
    }

    var body: some View {
        DashboardCard(title: "Cours Moodle",
                      subtitle: "Rattache chaque cours à son UE : ses échéances deviennent des devoirs et son contenu apparaît dans la fiche") {
            HStack(spacing: DS.Space.xs) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DS.Palette.inkTertiary)
                TextField("Filtrer", text: $query)
                    .textFieldStyle(.plain)
                    .font(DS.Typography.body)
            }
            .padding(.horizontal, DS.Space.sm)
            .frame(width: 200, height: 28)
            .cardSurface(radius: DS.Radius.field, fill: DS.Palette.surfaceRaised)
        } content: {
            if moodle.courses.isEmpty {
                Text(moodle.lastRefresh == nil ? "Chargement des cours…" : "Aucun cours suivi.")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkTertiary)
            } else if visible.isEmpty {
                Text("Aucun cours ne correspond à « \(query) ».")
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkTertiary)
            } else {
                VStack(spacing: DS.Space.xxs) {
                    ForEach(visible) { course in
                        MoodleCourseRow(moodleCourse: course, courses: courses)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MoodleCourseRow: View {
    @Environment(MoodleService.self) private var moodle
    @Environment(AppRouter.self) private var router
    let moodleCourse: MoodleCourse
    let courses: [Course]
    @State private var isHovered = false

    private var linked: Course? { moodle.linkedCourse(for: moodleCourse.id, in: courses) }

    var body: some View {
        HStack(spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(moodleCourse.fullName)
                    .font(DS.Typography.bodyEmphasis)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                HStack(spacing: DS.Space.xs) {
                    Text(moodleCourse.shortName)
                        .font(DS.Typography.codeSmall)
                        .foregroundStyle(DS.Palette.inkSecondary)
                        .lineLimit(1)
                    if !moodleCourse.category.isEmpty {
                        Text(moodleCourse.category)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(moodleCourse.fullName)

            if isHovered {
                Button {
                    NSWorkspace.shared.open(moodleCourse.viewURL)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(IconButtonStyle(diameter: 24))
                .help("Ouvrir dans Moodle")
                .transition(.opacity)
            }

            Group {
                if let progress = moodleCourse.progress {
                    HStack(spacing: DS.Space.xs) {
                        ProgressBar(progress: progress, tint: linked?.tint.color ?? DS.Palette.ink, height: 6)
                            .frame(width: 64)
                        Text(progress, format: .percent.precision(.fractionLength(0)))
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .frame(width: 36, alignment: .trailing)
                    }
                    .help("Progression d'achèvement")
                } else {
                    Color.clear
                }
            }
            .frame(width: 112)

            Text(moodle.overviewGrades[moodleCourse.id] ?? "—")
                .font(DS.Typography.code)
                .monospacedDigit()
                .foregroundStyle(moodle.overviewGrades[moodleCourse.id].map { $0 == "-" } ?? true
                                 ? DS.Palette.inkTertiary : DS.Palette.ink)
                .frame(width: 64, alignment: .trailing)
                .help("Note globale du cours")

            linkControl
                .frame(width: 184, alignment: .trailing)
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: 52)
        .hoverRow(isHovered: $isHovered)
        .contextMenu {
            Button("Ouvrir dans Moodle") { NSWorkspace.shared.open(moodleCourse.viewURL) }
            if let linked {
                Button("Ouvrir la fiche \(linked.code)") { router.open(courseCode: linked.code, semester: linked.semester) }
                Button("Détacher de \(linked.code)") { moodle.link(nil, to: linked) }
            }
        }
    }

    @ViewBuilder
    private var linkControl: some View {
        if let linked {
            Button {
                router.open(courseCode: linked.code, semester: linked.semester)
            } label: {
                CourseCodeLabel(code: linked.code, tint: linked.tint)
            }
            .buttonStyle(.plain)
            .help("Ouvrir la fiche \(linked.code)")
        } else {
            HStack(spacing: DS.Space.xxs) {
                if let suggestion = moodle.suggestedCourse(for: moodleCourse, in: courses) {
                    Button("→ \(suggestion.code)") { moodle.link(moodleCourse.id, to: suggestion) }
                        .buttonStyle(.tactile(.secondary, size: .small))
                        .help("Rattacher à \(suggestion.code) — \(suggestion.title)")
                }
                Menu {
                    Section("Rattacher à l'UE…") {
                        ForEach(courses.filter { $0.moodleCourseID == nil }) { course in
                            Button("\(course.code) — \(course.title)") { moodle.link(moodleCourse.id, to: course) }
                        }
                    }
                } label: {
                    Text("Rattacher…")
                }
                .menuStyle(.button)
                .buttonStyle(.tactile(.ghost, size: .small))
                .fixedSize()
                .disabled(!courses.contains { $0.moodleCourseID == nil })
            }
        }
    }
}
