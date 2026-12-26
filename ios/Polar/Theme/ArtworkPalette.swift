import SwiftUI

/// Represents a tonally balanced color palette extracted from episode artwork,
/// paired with a Helvet 2.0 WCAG-calibrated `PolarAccent` for app-wide accent unification.
public struct ArtworkPalette: Equatable, Sendable {
    // MARK: - Immersive Now Playing Canvas
    /// Dominant background canvas color for the full-screen player.
    public let dominant: Color
    /// Deepened anchor color for the dominant background gradient.
    public let dominantDark: Color
    /// Secondary structural surface color.
    public let secondary: Color
    /// Accent color for high-visibility focal elements in the dark Now Playing modal.
    public let accent: Color

    /// WCAG AA-calibrated Light/Dark adaptive accent derived from artwork.
    /// `nil` when artwork is missing or monochrome, causing Polar to fall back cleanly to Polar Electric Cyan.
    public let resolvedAccent: PolarAccent?

    // MARK: - WCAG-Calibrated Typography & Contrast (Dark Player Surface)
    public let textPrimary: Color
    public let textSecondary: Color
    public let textMuted: Color
    public let controlOnAccent: Color
    public let isBackgroundLight: Bool

    public init(
        dominant: Color,
        dominantDark: Color,
        secondary: Color,
        accent: Color,
        resolvedAccent: PolarAccent? = nil,
        textPrimary: Color,
        textSecondary: Color,
        textMuted: Color,
        controlOnAccent: Color,
        isBackgroundLight: Bool
    ) {
        self.dominant = dominant
        self.dominantDark = dominantDark
        self.secondary = secondary
        self.accent = accent
        self.resolvedAccent = resolvedAccent
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.textMuted = textMuted
        self.controlOnAccent = controlOnAccent
        self.isBackgroundLight = isBackgroundLight
    }

    /// Default obsidian palette aligned with Helvet 2.0 Dark chassis + Polar Electric Cyan.
    public static let `default` = ArtworkPalette(
        dominant: Color(red: 11/255, green: 11/255, blue: 12/255),      // #0B0B0C Helvet 2.0 Obsidian
        dominantDark: Color(red: 7/255, green: 7/255, blue: 8/255),
        secondary: Color(red: 25/255, green: 25/255, blue: 27/255),    // #19191B Helvet 2.0 Dark Surface
        accent: Color(red: 34/255, green: 211/255, blue: 238/255),     // #22D3EE Polar Electric Cyan
        resolvedAccent: nil,
        textPrimary: Color(red: 245/255, green: 244/255, blue: 241/255),
        textSecondary: Color(red: 158/255, green: 157/255, blue: 152/255),
        textMuted: Color(red: 133/255, green: 132/255, blue: 127/255),
        controlOnAccent: Color(red: 22/255, green: 22/255, blue: 20/255), // #161614
        isBackgroundLight: false
    )

    // MARK: - Hex Accessors for ActivityKit / Serialization
    public var dominantHex: String { dominant.toHex() }
    public var dominantDarkHex: String { dominantDark.toHex() }
    public var secondaryHex: String { secondary.toHex() }
    public var accentHex: String { accent.toHex() }
    public var textPrimaryHex: String { textPrimary.toHex() }
    public var textSecondaryHex: String { textSecondary.toHex() }
    public var controlOnAccentHex: String { controlOnAccent.toHex() }
}

// MARK: - Hex Color Conversion Extensions
public extension Color {
    func toHex() -> String {
        let uic = UIColor(self)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        uic.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(
            format: "#%02lX%02lX%02lX",
            lroundf(Float(r * 255)),
            lroundf(Float(g * 255)),
            lroundf(Float(b * 255))
        )
    }

    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch cleaned.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 255, 255, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}
