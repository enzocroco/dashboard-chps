import SwiftUI

/// Vue Mois : 6 semaines, jusqu'à 3 éléments par jour (échéances d'abord), clic → vue Jour.
struct MonthGridView: View {
    let days: [Date]
    let month: Date
    let events: [CachedEvent]
    let deadlines: [Assignment]
    let tints: [String: CourseTint]
    let openDay: (Date) -> Void

    private let weekdays = ["Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim"]
    private var calendar: Calendar { DS.calendar }

    var body: some View {
        VStack(spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.xs) {
                ForEach(weekdays, id: \.self) { label in
                    Text(label)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, DS.Space.xs)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: DS.Space.xs), count: 7),
                      spacing: DS.Space.xs) {
                ForEach(days, id: \.self) { day in
                    MonthCell(day: day,
                              isInMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
                              deadlines: deadlines.filter { calendar.isDate($0.dueDate, inSameDayAs: day) },
                              events: events.filter { calendar.isDate($0.start, inSameDayAs: day) },
                              tints: tints) {
                        openDay(day)
                    }
                }
            }
        }
        .padding(DS.Space.md)
        .cardSurface()
    }
}

private struct MonthCell: View {
    let day: Date
    let isInMonth: Bool
    let deadlines: [Assignment]
    let events: [CachedEvent]
    let tints: [String: CourseTint]
    let open: () -> Void

    @State private var isHovered = false

    private let limit = 3

    var body: some View {
        let isToday = DS.calendar.isDateInToday(day)
        let overflow = deadlines.count + events.count - limit

        Button(action: open) {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(day, format: .dateTime.day())
                    .font(DS.Typography.bodyEmphasis)
                    .monospacedDigit()
                    .foregroundStyle(isToday ? DS.Palette.onInk : (isInMonth ? DS.Palette.ink : DS.Palette.inkTertiary))
                    .frame(minWidth: 24, minHeight: 24)
                    .background { if isToday { Circle().fill(DS.Palette.ink) } }

                ForEach(deadlines.prefix(limit)) { assignment in
                    line(dot: assignment.isSubmitted ? DS.Palette.inkTertiary : DS.Palette.accent,
                         text: assignment.title, emphasized: !assignment.isSubmitted)
                }
                ForEach(events.prefix(max(0, limit - deadlines.count))) { event in
                    line(dot: event.courseCode.flatMap { tints[$0]?.color } ?? DS.Palette.inkTertiary,
                         text: event.isAllDay ? event.title : "\(TimeText.time(event.start)) \(event.title)",
                         emphasized: false)
                }
                if overflow > 0 {
                    Text("+ \(overflow)")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(DS.Space.xs)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .background(isHovered ? DS.Palette.surfaceRaised : (isInMonth ? DS.Palette.surface : DS.Palette.canvas),
                        in: RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                    .strokeBorder(isHovered ? DS.Palette.strokeStrong : DS.Palette.hairline, lineWidth: DS.Stroke.hairline)
            )
            .opacity(isInMonth ? 1 : 0.6)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .onHover { isHovered = $0 }
        .motion(DS.Motion.micro, value: isHovered)
    }

    private func line(dot: Color, text: String, emphasized: Bool) -> some View {
        HStack(spacing: DS.Space.xxs) {
            Circle().fill(dot).frame(width: 6, height: 6)
            Text(text)
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(emphasized ? DS.Palette.ink : DS.Palette.inkSecondary)
                .lineLimit(1)
        }
    }
}
