import SwiftUI

// MARK: - Carte

/// Surface de carte : écart de luminance + filet, sans ombre.
struct CardSurface: ViewModifier {
    var radius: CGFloat = DS.Radius.card
    var fill: Color = DS.Palette.surface
    var stroke: Color = DS.Palette.hairline

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(stroke, lineWidth: DS.Stroke.hairline)
            )
    }
}

extension View {
    func cardSurface(radius: CGFloat = DS.Radius.card,
                     fill: Color = DS.Palette.surface,
                     stroke: Color = DS.Palette.hairline) -> some View {
        modifier(CardSurface(radius: radius, fill: fill, stroke: stroke))
    }

    /// Ombre réservée aux éléments flottants.
    func floatingShadow() -> some View {
        shadow(color: DS.Elevation.floatingColor,
               radius: DS.Elevation.floatingRadius,
               x: 0, y: DS.Elevation.floatingY)
    }
}

/// Carte de tableau de bord avec en-tête titre + accessoire optionnel.
struct DashboardCard<Accessory: View, Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(title)
                        .font(DS.Typography.cardTitle)
                        .foregroundStyle(DS.Palette.ink)
                    if let subtitle {
                        Text(subtitle)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.inkTertiary)
                    }
                }
                Spacer(minLength: DS.Space.xs)
                accessory
            }
            content
        }
        .padding(DS.Space.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardSurface()
    }
}

extension DashboardCard where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = EmptyView()
        self.content = content()
    }
}

// MARK: - Surface de survol

/// Ligne cliquable : surface surélevée si sélectionnée, voile léger au survol.
struct HoverRow: ViewModifier {
    var isSelected = false
    var radius: CGFloat = DS.Radius.row
    @Binding var isHovered: Bool

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(isSelected ? DS.Palette.surfaceRaised : (isHovered ? DS.Palette.hoverFill : .clear))
            }
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .onHover { isHovered = $0 }
            .motion(DS.Motion.micro, value: isHovered)
    }
}

extension View {
    func hoverRow(isSelected: Bool = false, isHovered: Binding<Bool>) -> some View {
        modifier(HoverRow(isSelected: isSelected, isHovered: isHovered))
    }
}

// MARK: - Badges & étiquettes

/// Compteur dans un petit carré arrondi.
struct CountBadge: View {
    let count: Int
    var emphasized = false

    var body: some View {
        Text(count, format: .number)
            .font(DS.Typography.caption)
            .monospacedDigit()
            .foregroundStyle(emphasized ? DS.Palette.onInk : DS.Palette.inkSecondary)
            .padding(.horizontal, DS.Space.xxs)
            .frame(minWidth: 20, minHeight: 20)
            .background(emphasized ? DS.Palette.accent : DS.Palette.surfaceSunken,
                        in: RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
            .contentTransition(.numericText())
    }
}

/// Code UE en police mono (ex. CHPS-701).
struct CourseCodeLabel: View {
    let code: String
    let tint: CourseTint
    var showsDot = true

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            if showsDot {
                Circle().fill(tint.color).frame(width: 8, height: 8)
            }
            Text(code)
                .font(DS.Typography.code)
                .foregroundStyle(DS.Palette.inkSecondary)
        }
    }
}

/// Étiquette courte (type de devoir, statut).
struct Tag: View {
    let text: String
    var tone: Tone = .neutral

    enum Tone { case neutral, accent, success }

    var body: some View {
        Text(text)
            .font(DS.Typography.caption)
            .foregroundStyle(foreground)
            .padding(.horizontal, DS.Space.xs)
            .frame(height: 20)
            .background(background, in: Capsule())
    }

    private var foreground: Color {
        switch tone {
        case .neutral: DS.Palette.inkSecondary
        case .accent: DS.Palette.accent
        case .success: DS.Palette.success
        }
    }

    private var background: Color {
        switch tone {
        case .neutral: DS.Palette.surfaceSunken
        case .accent: DS.Palette.accentSoft
        case .success: DS.Palette.successSoft
        }
    }
}

/// Touche de clavier (↵, ⌘K…).
struct Keycap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DS.Typography.caption)
            .foregroundStyle(DS.Palette.inkTertiary)
            .padding(.horizontal, DS.Space.xxs)
            .frame(minWidth: 20, minHeight: 20)
            .background(DS.Palette.surfaceSunken,
                        in: RoundedRectangle(cornerRadius: DS.Radius.badge, style: .continuous))
    }
}

/// Libellé de section (barre latérale, groupes).
struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DS.Typography.caption)
            .foregroundStyle(DS.Palette.inkTertiary)
    }
}
