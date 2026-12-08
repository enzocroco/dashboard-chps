import SwiftUI

/// Design System « café clair » (mode clair uniquement).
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

    enum Palette {
        /// Fond de fenêtre (crème).
        static let canvas = Color(hex: 0xF4EFE7)
        /// Barre latérale : un cran plus foncé que le canevas.
        static let sidebar = Color(hex: 0xECE5DA)
        /// Surface des cartes.
        static let surface = Color(hex: 0xFBF8F3)
        /// Ligne sélectionnée, champs de saisie, carte survolée.
        static let surfaceRaised = Color(hex: 0xFFFDFA)
        /// Zones en creux : pistes de progression, conteneurs de pilules.
        static let surfaceSunken = Color(hex: 0xEBE4D9)

        /// Encre espresso.
        static let ink = Color(hex: 0x241C16)
        static let inkSecondary = Color(hex: 0x241C16, opacity: 0.62)
        static let inkTertiary = Color(hex: 0x241C16, opacity: 0.40)
        /// Texte posé sur un fond encre.
        static let onInk = Color(hex: 0xFBF8F3)

        static let hairline = Color(hex: 0x241C16, opacity: 0.08)
        static let strokeStrong = Color(hex: 0x241C16, opacity: 0.14)
        static let hoverFill = Color(hex: 0x241C16, opacity: 0.04)

        /// Accent unique : urgence, action principale secondaire.
        static let accent = Color(hex: 0xF26A2E)
        static let accentSoft = Color(hex: 0xF26A2E, opacity: 0.12)
        static let success = Color(hex: 0x5E8A5C)
        static let successSoft = Color(hex: 0x5E8A5C, opacity: 0.14)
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
        static let floatingColor = Color(hex: 0x241C16, opacity: 0.10)
        static let floatingRadius: CGFloat = 6
        static let floatingY: CGFloat = 2
    }
}

typealias DS = DesignTokens

// MARK: - Couleurs des UE (teintes désaturées, jamais en aplat plein)

extension CourseTint {
    var color: Color {
        switch self {
        case .sage: Color(hex: 0x7C9A76)
        case .slate: Color(hex: 0x6E7D8C)
        case .sand: Color(hex: 0xC49A5C)
        case .brick: Color(hex: 0xB0644A)
        case .plum: Color(hex: 0x8B6A7D)
        case .teal: Color(hex: 0x4E7E7B)
        }
    }

    var softColor: Color { color.opacity(0.14) }
}

// MARK: - Helpers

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
