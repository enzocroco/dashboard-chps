import SwiftUI

/// Bouton tactile : légère compression à la pression, variation de luminosité au survol.
struct TactileButtonStyle: ButtonStyle {
    enum Variant {
        /// Action principale : encre espresso.
        case primary
        /// Action importante ou urgente : orange.
        case accent
        /// Action secondaire : surface surélevée + filet.
        case secondary
        /// Action discrète : visible seulement au survol.
        case ghost
    }

    enum Size {
        case regular, small

        var height: CGFloat { self == .regular ? 32 : 24 }
        var horizontalPadding: CGFloat { self == .regular ? DS.Space.md : DS.Space.sm }
        var font: Font { self == .regular ? DS.Typography.bodyEmphasis : DS.Typography.caption }
    }

    var variant: Variant = .secondary
    var size: Size = .regular

    func makeBody(configuration: Configuration) -> some View {
        TactileButtonBody(configuration: configuration, variant: variant, size: size)
    }
}

private struct TactileButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let variant: TactileButtonStyle.Variant
    let size: TactileButtonStyle.Size

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(size.font)
            .labelStyle(TightLabelStyle())
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(foreground)
            .padding(.horizontal, size.horizontalPadding)
            .frame(height: size.height)
            .background(background, in: Capsule())
            .overlay {
                if variant == .secondary {
                    Capsule().strokeBorder(isHovered ? DS.Palette.strokeStrong : DS.Palette.hairline,
                                           lineWidth: DS.Stroke.hairline)
                }
            }
            .brightness(brightness)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
            .onHover { hovering in isHovered = hovering }
            .motion(DS.Motion.micro, value: isHovered)
            .motion(DS.Motion.micro, value: configuration.isPressed)
    }

    private var foreground: Color {
        switch variant {
        case .primary, .accent: DS.Palette.onInk
        case .secondary: DS.Palette.ink
        case .ghost: isHovered ? DS.Palette.ink : DS.Palette.inkSecondary
        }
    }

    private var background: Color {
        switch variant {
        case .primary: DS.Palette.ink
        case .accent: DS.Palette.accent
        case .secondary: DS.Palette.surfaceRaised
        case .ghost: isHovered ? DS.Palette.hoverFill : .clear
        }
    }

    private var brightness: Double {
        guard isEnabled else { return 0 }
        if configuration.isPressed { return -0.04 }
        switch variant {
        case .primary: return isHovered ? 0.06 : 0
        case .accent: return isHovered ? 0.04 : 0
        case .secondary, .ghost: return 0
        }
    }
}

/// Bouton icône circulaire (actions de carte, révélées au survol).
struct IconButtonStyle: ButtonStyle {
    var diameter: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, diameter: diameter)
    }
}

private struct IconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let diameter: CGFloat
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(isHovered ? DS.Palette.ink : DS.Palette.inkSecondary)
            .frame(width: diameter, height: diameter)
            .background(isHovered ? DS.Palette.surfaceSunken : DS.Palette.surfaceRaised, in: Circle())
            .overlay(Circle().strokeBorder(DS.Palette.hairline, lineWidth: DS.Stroke.hairline))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .contentShape(Circle())
            .onHover { isHovered = $0 }
            .motion(DS.Motion.micro, value: isHovered)
            .motion(DS.Motion.micro, value: configuration.isPressed)
    }
}

/// Label icône + texte avec un écart serré de 8pt.
struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: DS.Space.xs) {
            configuration.icon
            configuration.title
        }
    }
}

extension ButtonStyle where Self == TactileButtonStyle {
    static func tactile(_ variant: TactileButtonStyle.Variant = .secondary,
                        size: TactileButtonStyle.Size = .regular) -> TactileButtonStyle {
        TactileButtonStyle(variant: variant, size: size)
    }
}

extension ButtonStyle where Self == IconButtonStyle {
    static var icon: IconButtonStyle { IconButtonStyle() }
}
