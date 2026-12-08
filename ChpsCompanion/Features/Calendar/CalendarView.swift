import SwiftData
import SwiftUI

enum CalendarScope: String, CaseIterable, Hashable {
    case day = "Jour", week = "Semaine", month = "Mois"
}

/// Vue unifiée : cours importés (ADE / Google) + échéances des devoirs.
struct CalendarView: View {
    @Environment(CalendarSyncEngine.self) private var sync
    @Query(sort: \CachedEvent.start) private var events: [CachedEvent]
    @Query(sort: \Assignment.dueDate) private var assignments: [Assignment]
    @Query(sort: \Course.code) private var courses: [Course]

    @State private var scope: CalendarScope = .week
    @State private var anchor = Date.now

    private var calendar: Calendar { DS.calendar }

    private var visibleDays: [Date] {
        switch scope {
        case .day:
            return [calendar.startOfDay(for: anchor)]
        case .week:
            let start = calendar.dateInterval(of: .weekOfYear, for: anchor)?.start ?? anchor
            return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        case .month:
            let monthStart = calendar.dateInterval(of: .month, for: anchor)?.start ?? anchor
            let gridStart = calendar.dateInterval(of: .weekOfYear, for: monthStart)?.start ?? monthStart
            return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: gridStart) }
        }
    }

    private var tints: [String: CourseTint] {
        Dictionary(courses.map { ($0.code, $0.tint) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        let days = visibleDays
        let range = (days.first ?? anchor)...(calendar.date(byAdding: .day, value: 1, to: days.last ?? anchor) ?? anchor)
        let visibleEvents = events.filter { $0.end > range.lowerBound && $0.start < range.upperBound }
        let visibleDeadlines = assignments.filter { range.contains($0.dueDate) }

        VStack(alignment: .leading, spacing: DS.Space.lg) {
            header
            Group {
                switch scope {
                case .day, .week:
                    TimeGridView(days: days, events: visibleEvents, deadlines: visibleDeadlines, tints: tints)
                case .month:
                    MonthGridView(days: days, month: anchor, events: visibleEvents, deadlines: visibleDeadlines,
                                  tints: tints) { day in
                        anchor = day
                        scope = .day
                    }
                }
            }
            .transition(.opacity)
            .id(scope)

            if events.isEmpty {
                importHint
            }
        }
        .padding(DS.Space.xxl)
        .motion(DS.Motion.panel, value: scope)
        .motion(DS.Motion.panel, value: anchor)
    }

    // MARK: En-tête

    private var header: some View {
        HStack(alignment: .center, spacing: DS.Space.md) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(title)
                    .font(DS.Typography.pageTitle)
                    .foregroundStyle(DS.Palette.ink)
                    .contentTransition(.opacity)
                SyncStatusLine()
            }
            Spacer()
            HStack(spacing: DS.Space.xxs) {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.icon)
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                    .help("Précédent (⌘←)")
                Button("Aujourd'hui") { anchor = .now }
                    .buttonStyle(.tactile(.secondary, size: .small))
                    .keyboardShortcut("t", modifiers: .command)
                    .help("⌘T")
                Button { step(1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.icon)
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                    .help("Suivant (⌘→)")
            }
            PillPicker(options: CalendarScope.allCases, selection: $scope) { Text($0.rawValue) }
            Button {
                Task { await sync.syncNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.icon)
            .disabled(sync.status == .syncing)
            .help("Synchroniser maintenant")
            SettingsLink {
                Label("Connexions", systemImage: "link")
            }
            .buttonStyle(.tactile(.secondary))
        }
    }

    private var title: String {
        switch scope {
        case .day:
            return anchor.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(DS.locale)).capitalized
        case .week:
            let days = visibleDays
            guard let first = days.first, let last = days.last else { return "" }
            let week = calendar.component(.weekOfYear, from: first)
            let start = first.formatted(.dateTime.day().month(.abbreviated).locale(DS.locale))
            let end = last.formatted(.dateTime.day().month(.abbreviated).year().locale(DS.locale))
            return "Semaine \(week) · \(start) – \(end)"
        case .month:
            return anchor.formatted(.dateTime.month(.wide).year().locale(DS.locale)).capitalized
        }
    }

    private func step(_ direction: Int) {
        let component: Calendar.Component = switch scope {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
        anchor = calendar.date(byAdding: component, value: direction, to: anchor) ?? anchor
    }

    private var importHint: some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: "calendar.badge.plus")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(DS.Palette.inkSecondary)
                .frame(width: 18)
            Text("Aucun cours importé. Colle l'adresse iCal de ton emploi du temps ADE ou connecte Google Calendar pour voir tes cours à côté des échéances.")
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.inkSecondary)
            Spacer()
            SettingsLink {
                Text("Ouvrir les Réglages")
            }
            .buttonStyle(.tactile(.secondary, size: .small))
        }
        .padding(DS.Space.md)
        .cardSurface(radius: DS.Radius.row)
    }
}

// MARK: - Grille horaire (Jour / Semaine)

struct TimeGridView: View {
    let days: [Date]
    let events: [CachedEvent]
    let deadlines: [Assignment]
    let tints: [String: CourseTint]

    private let hourHeight: CGFloat = 48
    private let gutter: CGFloat = 48
    private var calendar: Calendar { DS.calendar }

    private var hours: ClosedRange<Int> {
        let timed = events.filter { !$0.isAllDay }
        let earliest = timed.map { calendar.component(.hour, from: $0.start) }.min() ?? 8
        let latest = timed.map { calendar.component(.hour, from: $0.end) + (calendar.component(.minute, from: $0.end) > 0 ? 1 : 0) }.max() ?? 19
        return min(8, earliest)...max(20, min(latest, 24))
    }

    var body: some View {
        let hours = hours
        VStack(spacing: 0) {
            // Jours
            HStack(spacing: 0) {
                Spacer().frame(width: gutter, height: 1)
                ForEach(days, id: \.self) { day in
                    DayHeader(day: day)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, DS.Space.sm)

            // Échéances et journées entières
            HStack(alignment: .top, spacing: 0) {
                Text("Rendus")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.inkTertiary)
                    .frame(width: gutter, alignment: .leading)
                    .padding(.top, DS.Space.xxs)
                ForEach(days, id: \.self) { day in
                    VStack(spacing: DS.Space.xxs) {
                        ForEach(deadlines.filter { calendar.isDate($0.dueDate, inSameDayAs: day) }) { assignment in
                            DeadlineChip(assignment: assignment, showsTime: days.count > 1)
                        }
                        ForEach(events.filter { $0.isAllDay && overlaps($0, day: day) }) { event in
                            AllDayChip(event: event, tint: event.courseCode.flatMap { tints[$0] })
                        }
                    }
                    .padding(.horizontal, DS.Space.xxs)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .top)
                }
            }
            .padding(.bottom, DS.Space.xs)

            Divider().overlay(DS.Palette.hairline)

            ScrollViewReader { proxy in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(hours), id: \.self) { hour in
                                Text(String(format: "%02d:00", hour))
                                    .font(DS.Typography.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(DS.Palette.inkTertiary)
                                    .padding(.top, DS.Space.xxs)
                                    .frame(width: gutter, height: hourHeight, alignment: .topLeading)
                                    .id(hour)
                            }
                        }
                        ForEach(days, id: \.self) { day in
                            DayColumn(day: day, hours: hours, hourHeight: hourHeight,
                                      events: events.filter { !$0.isAllDay && overlaps($0, day: day) },
                                      deadlines: deadlines.filter { calendar.isDate($0.dueDate, inSameDayAs: day) },
                                      tints: tints)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .onAppear {
                    if hours.lowerBound < 8 { proxy.scrollTo(8, anchor: .top) }
                }
            }
        }
        .padding(DS.Space.md)
        .cardSurface()
    }

    private func overlaps(_ event: CachedEvent, day: Date) -> Bool {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return event.start < end && event.end > start
    }
}

private struct DayHeader: View {
    let day: Date

    var body: some View {
        let isToday = DS.calendar.isDateInToday(day)
        HStack(spacing: DS.Space.xs) {
            Text(day.formatted(.dateTime.weekday(.abbreviated).locale(DS.locale)).capitalized)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.inkTertiary)
            Text(day, format: .dateTime.day())
                .font(DS.Typography.bodyEmphasis)
                .monospacedDigit()
                .foregroundStyle(isToday ? DS.Palette.onInk : DS.Palette.ink)
                .frame(minWidth: 24, minHeight: 24)
                .background {
                    if isToday { Circle().fill(DS.Palette.ink) }
                }
        }
    }
}

/// Colonne d'un jour : lignes horaires, cours positionnés (avec voies en cas de chevauchement),
/// repères d'échéance et ligne « maintenant ».
private struct DayColumn: View {
    let day: Date
    let hours: ClosedRange<Int>
    let hourHeight: CGFloat
    let events: [CachedEvent]
    let deadlines: [Assignment]
    let tints: [String: CourseTint]

    private var calendar: Calendar { DS.calendar }
    private var rangeStart: Date {
        calendar.date(bySettingHour: hours.lowerBound, minute: 0, second: 0, of: day) ?? day
    }
    private var totalHeight: CGFloat { CGFloat(hours.count) * hourHeight }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(Array(hours), id: \.self) { _ in
                        Rectangle()
                            .fill(DS.Palette.hairline)
                            .frame(height: 1)
                            .frame(maxHeight: hourHeight, alignment: .top)
                    }
                }
                Rectangle().fill(DS.Palette.hairline).frame(width: 1, height: totalHeight)

                ForEach(EventLayout.lanes(for: events), id: \.event.uid) { placed in
                    let laneWidth = (width - DS.Space.xxs * 2) / CGFloat(placed.laneCount)
                    EventBlock(event: placed.event,
                               tint: placed.event.courseCode.flatMap { tints[$0] })
                        .frame(width: max(laneWidth - DS.Space.xxs, 8), height: height(of: placed.event))
                        .offset(x: DS.Space.xxs + laneWidth * CGFloat(placed.lane), y: y(of: placed.event.start))
                }

                // Repère horaire seulement si l'échéance tombe dans la plage affichée (sinon : bande « Rendus »).
                ForEach(deadlines.filter { hours.contains(calendar.component(.hour, from: $0.dueDate)) }) { assignment in
                    Rectangle()
                        .fill(DS.Palette.accent)
                        .frame(width: width, height: 2)
                        .overlay(alignment: .leading) {
                            Circle().fill(DS.Palette.accent).frame(width: 8, height: 8).offset(x: -4)
                        }
                        .offset(y: y(of: assignment.dueDate))
                        .help("\(assignment.kind.rawValue) · \(assignment.title) — \(DateText.dayMonthTime(assignment.dueDate))")
                }

                if calendar.isDateInToday(day) {
                    TimelineView(.everyMinute) { context in
                        Rectangle()
                            .fill(DS.Palette.ink)
                            .frame(width: width, height: 1)
                            .overlay(alignment: .leading) {
                                Circle().fill(DS.Palette.ink).frame(width: 8, height: 8).offset(x: -4)
                            }
                            .offset(y: y(of: context.date))
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(height: totalHeight)
    }

    private func y(of date: Date) -> CGFloat {
        let minutes = date.timeIntervalSince(rangeStart) / 60
        return min(max(CGFloat(minutes) / 60 * hourHeight, 0), totalHeight)
    }

    private func height(of event: CachedEvent) -> CGFloat {
        max(y(of: event.end) - y(of: event.start) - 2, 20)
    }
}

/// Répartition des événements qui se chevauchent sur des voies côte à côte.
enum EventLayout {
    struct Placed {
        let event: CachedEvent
        let lane: Int
        let laneCount: Int
    }

    static func lanes(for events: [CachedEvent]) -> [Placed] {
        let sorted = events.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        var result: [Placed] = []
        var cluster: [(event: CachedEvent, lane: Int)] = []
        var laneEnds: [Date] = []
        var clusterEnd = Date.distantPast

        func flush() {
            let count = max(laneEnds.count, 1)
            result += cluster.map { Placed(event: $0.event, lane: $0.lane, laneCount: count) }
            cluster = []
            laneEnds = []
        }

        for event in sorted {
            if event.start >= clusterEnd { flush() }
            if let free = laneEnds.firstIndex(where: { $0 <= event.start }) {
                laneEnds[free] = event.end
                cluster.append((event, free))
            } else {
                laneEnds.append(event.end)
                cluster.append((event, laneEnds.count - 1))
            }
            clusterEnd = max(clusterEnd, event.end)
        }
        flush()
        return result
    }
}

private struct EventBlock: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var modelContext
    let event: CachedEvent
    let tint: CourseTint?

    @State private var isHovered = false
    @State private var isShowingDetail = false

    var body: some View {
        let color = tint?.color ?? DS.Palette.inkTertiary
        Button {
            isShowingDetail = true
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(2)
                Text(TimeText.range(event.start, event.end))
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.inkSecondary)
                if !event.location.isEmpty {
                    Text(event.location)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.leading, DS.Space.sm)
            .padding(.trailing, DS.Space.xxs)
            .padding(.vertical, DS.Space.xxs)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(isHovered ? color.opacity(0.24) : color.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .leading) {
                Capsule().fill(color).frame(width: 3).padding(.vertical, DS.Space.xxs).padding(.leading, DS.Space.xxs)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
        .popover(isPresented: $isShowingDetail, arrowEdge: .trailing) {
            EventDetail(event: event, tint: tint) { code in
                isShowingDetail = false
                if let course = try? modelContext.fetch(FetchDescriptor<Course>()).first(where: { $0.code == code }) {
                    router.open(courseCode: code, semester: course.semester)
                }
            }
        }
    }
}

private struct EventDetail: View {
    let event: CachedEvent
    let tint: CourseTint?
    let openCourse: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            if let code = event.courseCode, let tint {
                Button { openCourse(code) } label: {
                    HStack(spacing: DS.Space.xs) {
                        CourseCodeLabel(code: code, tint: tint)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DS.Palette.inkTertiary)
                    }
                }
                .buttonStyle(.plain)
            }
            Text(event.title)
                .font(DS.Typography.cardTitle)
                .foregroundStyle(DS.Palette.ink)
            Label {
                Text("\(DateText.dayMonth(event.start)) · \(TimeText.range(event.start, event.end))").monospacedDigit()
            } icon: {
                Image(systemName: "clock").frame(width: 18)
            }
            if !event.location.isEmpty {
                Label { Text(event.location) } icon: { Image(systemName: "mappin.and.ellipse").frame(width: 18) }
            }
            Label { Text(event.calendarName) } icon: { Image(systemName: "calendar").frame(width: 18) }
            if !event.notes.isEmpty {
                Divider().overlay(DS.Palette.hairline)
                ScrollView {
                    Text(event.notes)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
            }
        }
        .font(DS.Typography.body)
        .foregroundStyle(DS.Palette.inkSecondary)
        .symbolRenderingMode(.hierarchical)
        .padding(DS.Space.md)
        .frame(width: 288, alignment: .leading)
    }
}

struct DeadlineChip: View {
    @Environment(AppRouter.self) private var router
    let assignment: Assignment
    var showsTime = true
    @State private var isHovered = false

    var body: some View {
        Button {
            router.editAssignment(assignment)
        } label: {
            HStack(spacing: DS.Space.xxs) {
                Circle()
                    .fill(assignment.isSubmitted ? DS.Palette.inkTertiary : DS.Palette.accent)
                    .frame(width: 6, height: 6)
                if showsTime {
                    Text(TimeText.time(assignment.dueDate))
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkSecondary)
                }
                Text(assignment.title)
                    .foregroundStyle(assignment.isSubmitted ? DS.Palette.inkTertiary : DS.Palette.ink)
                    .strikethrough(assignment.isSubmitted)
                    .lineLimit(1)
            }
            .font(DS.Typography.caption)
            .padding(.horizontal, DS.Space.xs)
            .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
            .background(assignment.isSubmitted ? DS.Palette.surfaceSunken : DS.Palette.accentSoft.opacity(isHovered ? 1.6 : 1),
                        in: RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("\(assignment.course?.code ?? "") · \(assignment.kind.rawValue) · \(assignment.title) — \(DateText.dayMonthTime(assignment.dueDate))")
    }
}

private struct AllDayChip: View {
    let event: CachedEvent
    let tint: CourseTint?

    var body: some View {
        HStack(spacing: DS.Space.xxs) {
            Circle().fill(tint?.color ?? DS.Palette.inkTertiary).frame(width: 6, height: 6)
            Text(event.title).lineLimit(1)
        }
        .font(DS.Typography.caption)
        .foregroundStyle(DS.Palette.inkSecondary)
        .padding(.horizontal, DS.Space.xs)
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
        .help(event.title)
    }
}

enum TimeText {
    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(DS.locale))
    }

    static func range(_ start: Date, _ end: Date) -> String {
        "\(time(start)) – \(time(end))"
    }
}
