import AppKit
import SwiftUI

/// Design System « café » : crème en clair, espresso en sombre (suit le système).
///
/// Extrait des captures de référence :
/// - fond neutre chaud, cartes à peine plus claires, séparées par un filet de 1pt ;
/// - encre espresso pour la sélection et l'action principale ;
/// - un accent orange unique, réservé à l'urgence et à l'action importante ;
/// - grands chiffres fins en `.light` + `.monospacedDigit()`.
enum DesignTokens {

    static let locale = Locale(identifier: "fr_FR")

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.firstWeekday = 2 // lundi
        return calendar
    }

    // MARK: Couleurs

    /// Chaque couleur existe en clair (« café crème ») et en sombre (« espresso ») ;
    /// l'app suit l'apparence du système.
    enum Palette {
        /// Fond de fenêtre (crème / espresso).
        static let canvas = Color(light: 0xF4EFE7, dark: 0x1B1612)
        /// Barre latérale : un cran plus foncé que le canevas.
        static let sidebar = Color(light: 0xECE5DA, dark: 0x16120F)
        /// Surface des cartes.
        static let surface = Color(light: 0xFBF8F3, dark: 0x231D18)
        /// Ligne sélectionnée, champs de saisie, carte survolée.
        static let surfaceRaised = Color(light: 0xFFFDFA, dark: 0x2D261F)
        /// Zones en creux : pistes de progression, conteneurs de pilules.
        static let surfaceSunken = Color(light: 0xEBE4D9, dark: 0x14100D)

        /// Encre : espresso sur crème, crème sur espresso.
        static let ink = Color(light: 0x241C16, dark: 0xF1E9DE)
        static let inkSecondary = Color(light: 0x241C16, dark: 0xF1E9DE, lightOpacity: 0.62, darkOpacity: 0.66)
        static let inkTertiary = Color(light: 0x241C16, dark: 0xF1E9DE, lightOpacity: 0.40, darkOpacity: 0.44)
        /// Texte posé sur un fond encre.
        static let onInk = Color(light: 0xFBF8F3, dark: 0x1B1612)

        static let hairline = Color(light: 0x241C16, dark: 0xF1E9DE, lightOpacity: 0.08, darkOpacity: 0.09)
        static let strokeStrong = Color(light: 0x241C16, dark: 0xF1E9DE, lightOpacity: 0.14, darkOpacity: 0.18)
        static let hoverFill = Color(light: 0x241C16, dark: 0xF1E9DE, lightOpacity: 0.04, darkOpacity: 0.06)

        /// Accent unique : urgence, action principale secondaire.
        static let accent = Color(light: 0xF26A2E, dark: 0xF47B45)
        static let accentSoft = Color(light: 0xF26A2E, dark: 0xF47B45, lightOpacity: 0.12, darkOpacity: 0.18)
        static let success = Color(light: 0x5E8A5C, dark: 0x86B282)
        static let successSoft = Color(light: 0x5E8A5C, dark: 0x86B282, lightOpacity: 0.14, darkOpacity: 0.18)
    }

    // MARK: Espacements (grille 4pt)

    enum Space {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 20
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    // MARK: Rayons

    enum Radius {
        static let panel: CGFloat = 24
        static let card: CGFloat = 20
        static let row: CGFloat = 12
        static let field: CGFloat = 12
        static let badge: CGFloat = 6
    }

    enum Stroke {
        static let hairline: CGFloat = 1
    }

    // MARK: Typographie

    enum Typography {
        /// Grand chiffre (date du jour).
        static let display = Font.system(size: 56, weight: .light).monospacedDigit()
        /// Métrique de carte (compte à rebours, jauge).
        static let metric = Font.system(size: 36, weight: .light).monospacedDigit()
        static let metricSmall = Font.system(size: 24, weight: .light).monospacedDigit()
        static let pageTitle = Font.system(size: 24, weight: .semibold)
        static let title = Font.system(size: 20, weight: .semibold)
        static let cardTitle = Font.system(size: 14, weight: .semibold)
        static let body = Font.system(size: 13)
        static let bodyEmphasis = Font.system(size: 13, weight: .medium)
        static let caption = Font.system(size: 11, weight: .medium)
        static let code = Font.system(size: 12, weight: .medium, design: .monospaced)
        static let codeSmall = Font.system(size: 11, weight: .medium, design: .monospaced)
    }

    // MARK: Mouvement

    enum Motion {
        /// Survol, cases à cocher, boutons.
        static let micro = Animation.spring(response: 0.24, dampingFraction: 0.85)
        /// Panneaux, tiroirs, modales, changement de vue.
        static let panel = Animation.spring(response: 0.34, dampingFraction: 0.82)
    }

    // MARK: Élévation

    enum Elevation {
        /// Seule ombre autorisée : éléments flottants (palette, popovers).
        static let floatingColor = Color(light: 0x241C16, dark: 0x000000, lightOpacity: 0.10, darkOpacity: 0.45)
        static let floatingRadius: CGFloat = 6
        static let floatingY: CGFloat = 2
    }
}

typealias DS = DesignTokens

// MARK: - Couleurs des UE (teintes désaturées, jamais en aplat plein)

extension CourseTint {
    var color: Color {
        // En sombre, teintes éclaircies pour garder le contraste sur l'espresso.
        switch self {
        case .sage: Color(light: 0x7C9A76, dark: 0x93B28C)
        case .slate: Color(light: 0x6E7D8C, dark: 0x8C9BAA)
        case .sand: Color(light: 0xC49A5C, dark: 0xD4AE74)
        case .brick: Color(light: 0xB0644A, dark: 0xCB7C61)
        case .plum: Color(light: 0x8B6A7D, dark: 0xA98599)
        case .teal: Color(light: 0x4E7E7B, dark: 0x6C9C98)
        }
    }

    var softColor: Color { color.opacity(0.16) }
}

// MARK: - Helpers

extension Color {
    /// Couleur qui suit l'apparence du système (clair / sombre).
    init(light: UInt32, dark: UInt32, lightOpacity: Double = 1, darkOpacity: Double = 1) {
        let lightColor = NSColor(hex: light, alpha: lightOpacity)
        let darkColor = NSColor(hex: dark, alpha: darkOpacity)
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkColor : lightColor
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: CGFloat(alpha))
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

extension View {
    /// Applique une animation sauf si l'utilisateur a demandé à réduire les animations.
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(ReducedMotionAnimation(animation: animation, value: value))
    }
}

private struct ReducedMotionAnimation<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .easeOut(duration: 0.12) : animation, value: value)
    }
}
