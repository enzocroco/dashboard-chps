import SwiftData
import SwiftUI

struct DashboardView: View {
    @Environment(AppRouter.self) private var router
    @Query(sort: \Assignment.dueDate) private var assignments: [Assignment]
    @Query(sort: \TodoItem.createdAt) private var todos: [TodoItem]
    @Query(sort: \CachedEvent.start) private var events: [CachedEvent]

    let courses: [Course]

    var body: some View {
        // Recalcul à chaque minute pour que « aujourd'hui » et la matrice restent justes.
        TimelineView(.everyMinute) { context in
            let snapshot = DashboardSnapshot(courses: courses, assignments: assignments, todos: todos, events: events,
                                             semester: router.semester, now: context.date)
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xl) {
                    DashboardHeader(now: context.date, semester: router.semester, snapshot: snapshot)

                    HStack(alignment: .top, spacing: DS.Space.md) {
                        NextDeadlineCard(assignment: snapshot.nextAssignment)
                            .frame(maxWidth: .infinity)
                            .layoutPriority(1)
                        WeekProgressCard(done: snapshot.weekDone, total: snapshot.weekTotal)
                            .frame(width: 232)
                        KeyMetricsCard(snapshot: snapshot)
                            .frame(width: 264)
                    }
                    .frame(height: 232)

                    HStack(alignment: .top, spacing: DS.Space.md) {
                        WorkloadCard(weeks: snapshot.workload)
                            .frame(width: 344)
                        TodayCard(todos: snapshot.todayTodos)
                            .frame(maxWidth: .infinity)
                    }
                    .frame(minHeight: 248)

                    CourseProgressCard(courses: snapshot.semesterCourses)
                }
                .padding(DS.Space.xxl)
                .frame(maxWidth: 1280, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
        }
    }
}

// MARK: - En-tête

private struct DashboardHeader: View {
    @Environment(AppRouter.self) private var router
    let now: Date
    let semester: SemesterCode
    let snapshot: DashboardSnapshot

    var body: some View {
        HStack(alignment: .center, spacing: DS.Space.md) {
            Text(now, format: .dateTime.day().locale(DS.locale))
                .font(DS.Typography.display)
                .foregroundStyle(DS.Palette.ink)
            VStack(alignment: .leading, spacing: 0) {
                Text(now.formatted(.dateTime.weekday(.wide).locale(DS.locale)).capitalized)
                    .font(DS.Typography.bodyEmphasis)
                    .foregroundStyle(DS.Palette.ink)
                Text(now, format: .dateTime.month(.wide).year().locale(DS.locale))
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.inkSecondary)
            }
            Rectangle().fill(DS.Palette.hairline).frame(width: 1, height: 40).padding(.horizontal, DS.Space.xs)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(semester.level) · Semestre \(semester.rawValue)")
                    .font(DS.Typography.bodyEmphasis)
                    .foregroundStyle(DS.Palette.ink)
                Text("\(snapshot.semesterCourses.count) UE · \(snapshot.semesterECTS) ECTS")
                    .font(DS.Typography.body)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.inkSecondary)
            }
            if let next = snapshot.nextClass {
                Rectangle().fill(DS.Palette.hairline).frame(width: 1, height: 40).padding(.horizontal, DS.Space.xs)
                NextClassBlock(event: next, now: now)
            }
            Spacer()
            Button {
                router.go(.calendar)
            } label: {
                Label("Calendrier", systemImage: "calendar")
            }
            .buttonStyle(.tactile(.secondary))
            Button {
                router.newAssignment()
            } label: {
                Label("Nouveau devoir", systemImage: "plus")
            }
            .buttonStyle(.tactile(.primary))
            .help("⌘N")
        }
    }
}

/// « Prochain cours · CHPS-701 · 10:15 – 12:15 · Amphi 3 ».
private struct NextClassBlock: View {
    @Environment(AppRouter.self) private var router
    @Query(sort: \Course.code) private var courses: [Course]
    let event: CachedEvent
    let now: Date

    var body: some View {
        let course = courses.first { $0.code == event.courseCode }
        let isOngoing = event.start <= now
        Button {
            if let course { router.open(courseCode: course.code, semester: course.semester) } else { router.go(.calendar) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: DS.Space.xs) {
                    Text(isOngoing ? "En cours" : "Prochain cours")
                        .font(DS.Typography.bodyEmphasis)
                        .foregroundStyle(isOngoing ? DS.Palette.accent : DS.Palette.ink)
                    if let course {
                        CourseCodeLabel(code: course.code, tint: course.tint)
                    }
                }
                Text(detail)
                    .font(DS.Typography.body)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.inkSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .help(event.title)
    }

    private var detail: String {
        var parts = [DS.calendar.isDate(event.start, inSameDayAs: now)
            ? TimeText.range(event.start, event.end)
            : "\(DateText.relativeDay(event.start)) \(TimeText.time(event.start))"]
        if event.courseCode == nil { parts.append(event.title) }
        if !event.location.isEmpty { parts.append(event.location) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Prochain rendu

private struct NextDeadlineCard: View {
    @Environment(AppRouter.self) private var router
    let assignment: Assignment?

    var body: some View {
        DashboardCard(title: "Prochain rendu") {
            if let assignment, let course = assignment.course {
                Button {
                    router.open(courseCode: course.code, semester: course.semester)
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        CourseCodeLabel(code: course.code, tint: course.tint)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DS.Palette.inkTertiary)
                    }
                }
                .buttonStyle(.plain)
                .help("Ouvrir la fiche \(course.code)")
            }
        } content: {
            if let assignment {
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    HStack(spacing: DS.Space.xs) {
                        Tag(text: assignment.kind.rawValue)
                        if assignment.isUrgent {
                            Tag(text: "Moins de 48 h", tone: .accent)
                        }
                        if assignment.priority == .high {
                            Tag(text: "Priorité haute", tone: .accent)
                        }
                    }
                    Text(assignment.title)
                        .font(DS.Typography.title)
                        .foregroundStyle(DS.Palette.ink)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    HStack(alignment: .lastTextBaseline) {
                        Countdown(target: assignment.dueDate, urgent: assignment.isUrgent)
                        Spacer()
                        Text(DateText.dayMonthTime(assignment.dueDate))
                            .font(DS.Typography.body)
                            .monospacedDigit()
                            .foregroundStyle(DS.Palette.inkSecondary)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Spacer(minLength: 0)
                    Text("Aucun rendu à venir")
                        .font(DS.Typography.title)
                        .foregroundStyle(DS.Palette.ink)
                    Text("Les devoirs datés de ce semestre apparaîtront ici avec un compte à rebours.")
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.inkSecondary)
                }
            }
        }
    }
}

/// Compte à rebours « 2j 14:25:34 », rafraîchi chaque seconde.
private struct Countdown: View {
    let target: Date
    let urgent: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(target.timeIntervalSince(context.date)))
            let days = remaining / 86_400
            let hours = (remaining % 86_400) / 3600
            let minutes = (remaining % 3600) / 60
            let seconds = remaining % 60
            HStack(alignment: .lastTextBaseline, spacing: DS.Space.xs) {
                if days > 0 {
                    Text("\(days)")
                        .font(DS.Typography.metric)
                    Text(days > 1 ? "jours" : "jour")
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.inkSecondary)
                }
                Text(String(format: "%02d:%02d:%02d", hours, minutes, seconds))
                    .font(DS.Typography.metric)
                    .contentTransition(.numericText(countsDown: true))
            }
            .foregroundStyle(urgent ? DS.Palette.accent : DS.Palette.ink)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Temps restant")
        }
    }
}

// MARK: - Progression de la semaine

private struct WeekProgressCard: View {
    let done: Int
    let total: Int

    var body: some View {
        DashboardCard(title: "Cette semaine", subtitle: "Tâches datées") {
            ArcGauge(progress: total > 0 ? Double(done) / Double(total) : 0) {
                VStack(spacing: 0) {
                    HStack(alignment: .lastTextBaseline, spacing: 2) {
                        Text("\(done)")
                            .font(DS.Typography.metricSmall)
                            .foregroundStyle(DS.Palette.ink)
                        Text("/\(total)")
                            .font(DS.Typography.body)
                            .foregroundStyle(DS.Palette.inkTertiary)
                    }
                    .monospacedDigit()
                    Text(total == 0 ? "rien de daté" : "terminées")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Métriques clé → valeur

private struct KeyMetricsCard: View {
    let snapshot: DashboardSnapshot

    var body: some View {
        DashboardCard(title: "Semestre") {
            VStack(spacing: 0) {
                row("Crédits ECTS", value: "\(snapshot.semesterECTS) / \(SemesterCode.expectedECTS)",
                    highlight: snapshot.semesterECTS != SemesterCode.expectedECTS)
                Divider().overlay(DS.Palette.hairline)
                row("Tâches ouvertes", value: "\(snapshot.openTodos)")
                Divider().overlay(DS.Palette.hairline)
                row("Rendus sous 7 jours", value: "\(snapshot.assignmentsWithin7Days)",
                    highlight: snapshot.assignmentsWithin7Days > 2)
                Divider().overlay(DS.Palette.hairline)
                row("Moyenne provisoire",
                    value: snapshot.provisionalAverage.map { "\(GradeText.format($0)) / 20" } ?? "—")
            }
        }
    }

    private func row(_ label: String, value: String, highlight: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkSecondary)
            Spacer()
            Text(value)
                .font(DS.Typography.bodyEmphasis)
                .monospacedDigit()
                .foregroundStyle(highlight ? DS.Palette.accent : DS.Palette.ink)
        }
        .frame(height: 36)
    }
}

// MARK: - Charge

private struct WorkloadCard: View {
    let weeks: [[WorkloadMatrix.Day]]

    var body: some View {
        DashboardCard(title: "Charge", subtitle: "Échéances sur 4 semaines") {
            WorkloadLegend()
        } content: {
            WorkloadMatrix(weeks: weeks, dotSize: 24)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - À faire aujourd'hui

private struct TodayCard: View {
    let todos: [TodoItem]

    var body: some View {
        DashboardCard(title: "À faire aujourd'hui",
                      subtitle: overdueCount > 0 ? "\(overdueCount) en retard" : nil) {
            CountBadge(count: todos.count, emphasized: overdueCount > 0)
        } content: {
            if todos.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Spacer(minLength: 0)
                    Text("Rien d'urgent")
                        .font(DS.Typography.bodyEmphasis)
                        .foregroundStyle(DS.Palette.ink)
                    Text("Aucune tâche datée d'aujourd'hui ou en retard.")
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.inkSecondary)
                    Spacer(minLength: 0)
                }
            } else {
                VStack(spacing: DS.Space.xxs) {
                    ForEach(todos.prefix(6)) { item in
                        TodoRow(item: item, showsCourse: true)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if todos.count > 6 {
                        Text("+ \(todos.count - 6) autres")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.inkTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, DS.Space.sm)
                    }
                }
                .motion(DS.Motion.panel, value: todos.map(\.persistentModelID))
            }
        }
    }

    private var overdueCount: Int { todos.filter(\.isOverdue).count }
}

// MARK: - Progression par UE

private struct CourseProgressCard: View {
    let courses: [Course]

    var body: some View {
        DashboardCard(title: "Progression par UE", subtitle: "Tâches terminées · prochain rendu · moyenne provisoire") {
            VStack(spacing: 0) {
                ForEach(courses) { course in
                    CourseProgressRow(course: course)
                    if course.id != courses.last?.id {
                        Divider().overlay(DS.Palette.hairline).padding(.horizontal, DS.Space.sm)
                    }
                }
            }
        }
    }
}

private struct CourseProgressRow: View {
    @Environment(AppRouter.self) private var router
    let course: Course
    @State private var isHovered = false

    var body: some View {
        Button {
            router.open(courseCode: course.code, semester: course.semester)
        } label: {
            HStack(spacing: DS.Space.md) {
                CourseCodeLabel(code: course.code, tint: course.tint)
                    .frame(width: 96, alignment: .leading)
                Text(course.title)
                    .font(DS.Typography.body)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                let done = course.todos.count - course.openTodos.count
                HStack(spacing: DS.Space.sm) {
                    ProgressBar(progress: course.todoProgress, tint: course.tint.color, height: 8)
                        .frame(width: 144)
                    Text("\(done)/\(course.todos.count)")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkSecondary)
                        .frame(width: 36, alignment: .trailing)
                }

                Group {
                    if let next = course.nextAssignment {
                        Text(DateText.relativeDay(next.dueDate))
                            .foregroundStyle(next.isUrgent ? DS.Palette.accent : DS.Palette.inkSecondary)
                    } else {
                        Text("—").foregroundStyle(DS.Palette.inkTertiary)
                    }
                }
                .font(DS.Typography.body)
                .monospacedDigit()
                .frame(width: 112, alignment: .leading)

                Text(course.provisionalAverage.map(GradeText.format) ?? "—")
                    .font(DS.Typography.bodyEmphasis)
                    .monospacedDigit()
                    .foregroundStyle(course.provisionalAverage == nil ? DS.Palette.inkTertiary : DS.Palette.ink)
                    .frame(width: 40, alignment: .trailing)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .opacity(isHovered ? 1 : 0)
                    .offset(x: isHovered ? 0 : -4)
            }
            .padding(.horizontal, DS.Space.sm)
            .frame(height: 44)
            .hoverRow(isHovered: $isHovered)
        }
        .buttonStyle(.plain)
    }
}
