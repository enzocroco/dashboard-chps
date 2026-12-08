import SwiftUI

// MARK: - Hachures

/// Hachures diagonales : marquent ce qui n'est pas planifié ou pas encore fait.
struct Hatching: View {
    var color: Color = DS.Palette.ink.opacity(0.07)
    var spacing: CGFloat = 8
    var lineWidth: CGFloat = 1

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += spacing
            }
            context.stroke(path, with: .color(color), lineWidth: lineWidth)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Barre de progression

/// Barre fine : la partie faite est pleine, le reste est hachuré.
struct ProgressBar: View {
    let progress: Double
    var tint: Color = DS.Palette.ink
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(DS.Palette.surfaceSunken)
                Hatching(color: DS.Palette.ink.opacity(0.08), spacing: 4)
                    .clipShape(Capsule())
                Capsule()
                    .fill(tint)
                    .frame(width: max(progress > 0 ? height : 0, proxy.size.width * clamped))
            }
        }
        .frame(height: height)
        .motion(DS.Motion.panel, value: progress)
        .accessibilityElement()
        .accessibilityValue(Text(clamped, format: .percent.precision(.fractionLength(0))))
    }

    private var clamped: Double { min(max(progress, 0), 1) }
}

// MARK: - Jauge en arc

/// Arc sur 270° avec graduations fines, inspiré des cadrans de référence.
struct ArcGauge<Center: View>: View {
    let progress: Double
    var tint: Color = DS.Palette.accent
    var lineWidth: CGFloat = 8
    @ViewBuilder var center: Center

    private let span = 0.75

    var body: some View {
        ZStack {
            Canvas { context, size in
                let radius = min(size.width, size.height) / 2 - lineWidth - 8
                let origin = CGPoint(x: size.width / 2, y: size.height / 2)
                let ticks = 36
                for index in 0...ticks {
                    let fraction = Double(index) / Double(ticks)
                    let angle = Angle.degrees(135 + 270 * fraction).radians
                    let length: CGFloat = index.isMultiple(of: 6) ? 6 : 3
                    let start = CGPoint(x: origin.x + cos(angle) * radius,
                                        y: origin.y + sin(angle) * radius)
                    let end = CGPoint(x: origin.x + cos(angle) * (radius - length),
                                      y: origin.y + sin(angle) * (radius - length))
                    var path = Path()
                    path.move(to: start)
                    path.addLine(to: end)
                    context.stroke(path, with: .color(DS.Palette.inkTertiary.opacity(0.6)), lineWidth: 1)
                }
            }

            Circle()
                .trim(from: 0, to: span)
                .stroke(DS.Palette.surfaceSunken, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(135))
                .padding(lineWidth / 2)

            Circle()
                .trim(from: 0, to: span * min(max(progress, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(135))
                .padding(lineWidth / 2)

            center
        }
        .aspectRatio(1, contentMode: .fit)
        .motion(DS.Motion.panel, value: progress)
    }
}

// MARK: - Matrice de charge

/// Grille jours × semaines : l'intensité de l'orange suit le nombre d'échéances.
struct WorkloadMatrix: View {
    struct Day: Identifiable {
        let date: Date
        let load: Int
        let isToday: Bool
        let isPast: Bool
        var id: Date { date }
    }

    let weeks: [[Day]]
    var dotSize: CGFloat = 16

    private let weekdaySymbols = ["L", "M", "M", "J", "V", "S", "D"]

    var body: some View {
        Grid(horizontalSpacing: DS.Space.xs, verticalSpacing: DS.Space.xs) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.inkTertiary)
                }
            }
            ForEach(Array(weeks.enumerated()), id: \.offset) { index, week in
                GridRow {
                    Text(index == 0 ? "Sem." : "+\(index)")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.inkTertiary)
                        .gridColumnAlignment(.leading)
                    ForEach(week) { day in
                        dot(for: day)
                    }
                }
            }
        }
    }

    private func dot(for day: Day) -> some View {
        Circle()
            .fill(fill(for: day))
            .overlay {
                if day.isToday {
                    Circle().strokeBorder(DS.Palette.ink, lineWidth: 1.5).padding(-3)
                }
            }
            .frame(width: dotSize, height: dotSize)
            .opacity(day.isPast && !day.isToday ? 0.45 : 1)
            .help(Text(helpText(for: day)))
            .accessibilityElement()
            .accessibilityLabel(Text(helpText(for: day)))
    }

    private func fill(for day: Day) -> Color {
        switch day.load {
        case 0: DS.Palette.surfaceSunken
        case 1: DS.Palette.accent.opacity(0.35)
        case 2: DS.Palette.accent.opacity(0.65)
        default: DS.Palette.accent
        }
    }

    private func helpText(for day: Day) -> String {
        let date = day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(DS.locale))
        switch day.load {
        case 0: return "\(date) — rien de prévu"
        case 1: return "\(date) — 1 échéance"
        default: return "\(date) — \(day.load) échéances"
        }
    }
}

/// Légende de la matrice de charge.
struct WorkloadLegend: View {
    var body: some View {
        HStack(spacing: DS.Space.sm) {
            item(DS.Palette.surfaceSunken, "0")
            item(DS.Palette.accent.opacity(0.35), "1")
            item(DS.Palette.accent.opacity(0.65), "2")
            item(DS.Palette.accent, "3+")
        }
    }

    private func item(_ color: Color, _ label: String) -> some View {
        HStack(spacing: DS.Space.xxs) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label)
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Palette.inkTertiary)
        }
    }
}
