import AppKit
import Observation
import SwiftUI

/// A color scheme for the whole app, optionally recoloring doc pages to match.
struct Theme: Identifiable, Equatable {
    struct Palette: Equatable {
        let red, orange, yellow, green, aqua, blue, purple, gray: UInt32
    }

    let id: String
    let name: String
    let subtitle: String
    /// nil follows the macOS appearance.
    let scheme: ColorScheme?
    /// Window background, deepest background (sidebar / edges), raised surface.
    let background: UInt32?
    let backgroundDeep: UInt32?
    let surface: UInt32?
    let text: UInt32?
    let accent: UInt32?
    let palette: Palette?

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    var isSystem: Bool { background == nil }

    // MARK: Resolved colors

    var accentColor: Color { accent.map(Color.init(hex:)) ?? .accentColor }
    var textColor: Color? { text.map(Color.init(hex:)) }

    func color(_ swatch: Swatch) -> Color {
        guard let palette else { return swatch.systemColor }
        let hex: UInt32 = switch swatch {
        case .red: palette.red
        case .orange, .brown: palette.orange
        case .yellow: palette.yellow
        case .green: palette.green
        case .aqua, .teal, .mint, .cyan: palette.aqua
        case .blue, .indigo: palette.blue
        case .purple, .pink: palette.purple
        case .gray: palette.gray
        }
        return Color(hex: hex)
    }

    /// Nine colors for the ambient mesh gradient behind home / catalog / reader.
    func meshColors(dark: Bool) -> [Color] {
        guard let background, let deep = backgroundDeep, let palette else {
            return dark ? AmbientBackground.systemDark : AmbientBackground.systemLight
        }
        let accent = accent ?? palette.blue
        let isDarkTheme = scheme == .dark
        let amount = isDarkTheme ? 0.10 : 0.07
        return [
            Color(hex: deep), Color(hex: mix(background, accent, amount)), Color(hex: mix(deep, palette.purple, amount * 0.8)),
            Color(hex: mix(background, palette.blue, amount * 0.7)), Color(hex: background), Color(hex: mix(background, palette.yellow, amount * 0.6)),
            Color(hex: mix(deep, palette.aqua, amount * 0.7)), Color(hex: mix(background, accent, amount * 0.5)), Color(hex: deep),
        ]
    }

    /// How doc pages are recolored: page white → `paper`, page black → `ink`. nil leaves pages untouched.
    func pageColors(systemDark: Bool) -> (paper: UInt32, ink: UInt32)? {
        if let background, let text { return (scheme == .dark ? (backgroundDeep ?? background) : background, text) }
        return systemDark ? (0x1E1E1F, 0xE4E4E6) : nil
    }
}

/// Semantic colors used for entry-type badges; themes map them onto their palette.
enum Swatch {
    case red, orange, yellow, green, aqua, blue, purple, gray, pink, brown, teal, indigo, mint, cyan

    var systemColor: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .aqua, .teal: .teal
        case .blue: .blue
        case .purple: .purple
        case .gray: .gray
        case .pink: .pink
        case .brown: .brown
        case .indigo: .indigo
        case .mint: .mint
        case .cyan: .cyan
        }
    }
}

extension Theme {
    /// The app's one and only theme.
    static let gruvboxDarkHard = Theme(
        id: "gruvbox-dark-hard", name: "Gruvbox Dark Hard", subtitle: "Retro groove, high contrast",
        scheme: .dark, background: 0x282828, backgroundDeep: 0x1D2021, surface: 0x3C3836, text: 0xEBDBB2, accent: 0xD65D0E,
        palette: .init(red: 0xFB4934, orange: 0xFE8019, yellow: 0xFABD2F, green: 0xB8BB26,
                       aqua: 0x8EC07C, blue: 0x83A598, purple: 0xD3869B, gray: 0x928374)
    )
}

/// Holds the app theme (fixed to Gruvbox Dark Hard), readable from any view.
@Observable
@MainActor
final class ThemeStore {
    static let shared = ThemeStore()

    let current = Theme.gruvboxDarkHard

    private init() {}
}

/// Shorthand for the current theme's accent, used where `Color.accentColor` would be.
@MainActor
enum ThemeColors {
    static var accent: Color { ThemeStore.shared.current.accentColor }
    static func swatch(_ swatch: Swatch) -> Color { ThemeStore.shared.current.color(swatch) }
    /// Gruvbox bg2: the fill for buttons, so orange stays reserved for small accents.
    static let button = Color(hex: 0x504945)
}

extension View {
    /// Solid Gruvbox card surface. Much cheaper than live glass in long scrolling grids.
    func cardSurface(cornerRadius: CGFloat, hovering: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color(hex: hovering ? 0x32302F : 0x282828))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color(hex: hovering ? 0x504945 : 0x3C3836), lineWidth: 1)
        )
    }
}

extension View {
    /// Gruvbox-neutral glass button (warm gray instead of the orange accent).
    func neutralButton(prominent: Bool = false) -> some View {
        Group {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        }
        .tint(ThemeColors.button)
    }
}

// MARK: - Helpers

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Linear blend of two hex colors.
func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
    func channel(_ shift: UInt32) -> UInt32 {
        let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
        return UInt32((x + (y - x) * t).rounded()) << shift
    }
    return channel(16) | channel(8) | channel(0)
}
