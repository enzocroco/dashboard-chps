import SwiftData
import SwiftUI

/// Gestionnaire de devoirs : regroupés par échéance, filtrables par statut et par UE.
struct AssignmentsView: View {
    @Environment(AppRouter.self) private var router
    @Query(sort: \Assignment.dueDate) private var assignments: [Assignment]
    @Query(sort: \Course.code) private var courses: [Course]

    enum Filter: String, CaseIterable, Hashable {
        case upcoming = "À rendre", submitted = "Rendus", all = "Tous"
    }

    @State private var filter: Filter = .upcoming
    @State private var courseFilter: String?

    private struct Group: Identifiable {
        let id: String
        let title: String
        let items: [Assignment]
        var isAlert = false
    }

    private var filtered: [Assignment] {
        assignments.filter { assignment in
            let statusOK: Bool = switch filter {
            case .upcoming: !assignment.isSubmitted
            case .submitted: assignment.isSubmitted
            case .all: true
            }
            return statusOK && (courseFilter == nil || assignment.course?.code == courseFilter)
        }
    }

    private var groups: [Group] {
        let now = Date.now
        let calendar = DS.calendar
        let weekEnd = calendar.dateInterval(of: .weekOfYear, for: now)?.end ?? now
        let open = filtered.filter { !$0.isSubmitted }
        let done = filtered.filter(\.isSubmitted).sorted { $0.dueDate > $1.dueDate }
        return [
            Group(id: "late", title: "En retard", items: open.filter { $0.dueDate < now }, isAlert: true),
            Group(id: "week", title: "Cette semaine", items: open.filter { $0.dueDate >= now && $0.dueDate < weekEnd }),
            Group(id: "later", title: "Plus tard", items: open.filter { $0.dueDate >= weekEnd }),
            Group(id: "done", title: "Rendus", items: done),
        ].filter { !$0.items.isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                header

                if courses.isEmpty {
                    emptyState(title: "Ajoute d'abord une UE",
                               message: "Chaque devoir est rattaché à une matière : crée une UE pour commencer.",
                               actionTitle: "Nouvelle UE") { router.newCourse() }
                } else if groups.isEmpty {
                    emptyState(title: filter == .submitted ? "Aucun devoir rendu" : "Aucun devoir à rendre",
                               message: "Ajoute un TP, un projet ou un examen avec ⌘N : il apparaîtra ici, sur le tableau de bord et dans Google Calendar si la synchronisation est activée.",
                               actionTitle: "Nouveau devoir") { router.newAssignment(courseCode: courseFilter) }
                } else {
                    VStack(alignment: .leading, spacing: DS.Space.xl) {
                        ForEach(groups) { group in
                            VStack(alignment: .leading, spacing: DS.Space.xs) {
                                HStack(spacing: DS.Space.xs) {
                                    Text(group.title)
                                        .font(DS.Typography.cardTitle)
                                        .foregroundStyle(group.isAlert ? DS.Palette.accent : DS.Palette.ink)
                                    CountBadge(count: group.items.count, emphasized: group.isAlert)
                                }
                                .padding(.horizontal, DS.Space.sm)

                                VStack(spacing: DS.Space.xxs) {
                                    ForEach(group.items) { assignment in
                                        AssignmentListRow(assignment: assignment)
                                            .transition(.opacity)
                                    }
                                }
                                .padding(DS.Space.xs)
                                .cardSurface()
                            }
                        }
                    }
                    .motion(DS.Motion.panel, value: filtered.map(\.persistentModelID))
                    .motion(DS.Motion.panel, value: filtered.map(\.isSubmitted))
                }
            }
            .padding(DS.Space.xxl)
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text("Devoirs")
                    .font(DS.Typography.pageTitle)
                    .foregroundStyle(DS.Palette.ink)
                SyncStatusLine()
            }
            Spacer()
            courseMenu
            PillPicker(options: Filter.allCases, selection: $filter) { Text($0.rawValue) }
            Button {
                router.newAssignment(courseCode: courseFilter)
            } label: {
                Label("Nouveau devoir", systemImage: "plus")
            }
            .buttonStyle(.tactile(.primary))
            .help("⌘N")
        }
    }

    private var courseMenu: some View {
        Menu {
            Button("Toutes les UE") { courseFilter = nil }
            Divider()
            ForEach(courses) { course in
                Button("\(course.code) — \(course.title)") { courseFilter = course.code }
            }
        } label: {
            HStack(spacing: DS.Space.xs) {
                if let code = courseFilter, let course = courses.first(where: { $0.code == code }) {
                    CourseCodeLabel(code: course.code, tint: course.tint)
                } else {
                    Image(systemName: "line.3.horizontal.decrease")
                    Text("Toutes les UE")
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.tactile(.secondary))
        .fixedSize()
    }

    private func emptyState(title: String, message: String, actionTitle: String,
                            action: @escaping () -> Void) -> some View {
        ContentUnavailableView {
            Label {
                Text(title).font(DS.Typography.title).foregroundStyle(DS.Palette.ink)
            } icon: {
                Image(systemName: "tray")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(DS.Palette.inkTertiary)
            }
        } description: {
            Text(message)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkSecondary)
                .frame(maxWidth: 420)
        } actions: {
            Button(actionTitle, action: action)
                .buttonStyle(.tactile(.primary))
        }
        .frame(maxWidth: .infinity, minHeight: 360)
    }
}

/// « Synchronisé il y a 3 min », « Non connecté à Google », ou l'erreur en cours.
struct SyncStatusLine: View {
    @Environment(CalendarSyncEngine.self) private var sync

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            switch sync.status {
            case .syncing:
                ProgressView().controlSize(.mini)
                Text("Synchronisation…")
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.Palette.accent)
                Text(message).lineLimit(1).foregroundStyle(DS.Palette.accent).help(message)
            case .idle:
                if !sync.isSignedIn {
                    Image(systemName: "calendar.badge.exclamationmark")
                    Text("Google Calendar non connecté")
                } else if let last = sync.lastSync {
                    Image(systemName: "checkmark.circle")
                    Text("Synchronisé \(last.formatted(.relative(presentation: .named).locale(DS.locale)))")
                } else {
                    Image(systemName: "calendar")
                    Text("Google Calendar connecté")
                }
            }
            if !sync.isSignedIn, case .idle = sync.status {
                SettingsLink {
                    Text("Connecter…")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .font(DS.Typography.caption)
        .foregroundStyle(DS.Palette.inkTertiary)
        .symbolRenderingMode(.hierarchical)
    }
}
