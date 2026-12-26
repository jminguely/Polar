import SwiftUI

/// Adaptive Helvet 2.0 design bridge for Polar (iOS, iPadOS & macOS Catalyst).
/// All surfaces, hairlines, inks, and the unified precision accent delegate to `HelvetTheme`.
public enum BrandTheme {
    // MARK: - Adaptive Monochrome Chassis (Helvet 2.0)
    public static let bgPrimary = HelvetTheme.canvas
    public static let bgSecondary = HelvetTheme.surfaceSubtle
    public static let bgCard = HelvetTheme.surface
    public static let bgCardHover = HelvetTheme.listSelection

    // Unified Precision Accent (Podcast artwork accent when playing, Polar Electric Cyan by default)
    public static let alabaster = HelvetTheme.inkPrimary
    public static var cyan: Color { HelvetTheme.accent }
    public static var accentFill: Color { HelvetTheme.accentFill }
    public static let blue = HelvetTheme.info
    public static let purple = HelvetTheme.info
    public static let indigo = HelvetTheme.info

    // Restrained Semantic Micro-Indicators
    public static let emerald = HelvetTheme.positive
    public static let amber = HelvetTheme.warning
    public static let rose = HelvetTheme.critical

    // Flat precision fills
    public static var brandGradient: Color { HelvetTheme.accentFill }
    public static var cardGradient: Color { HelvetTheme.surface }

    // Ink & Hairline Hierarchy
    public static let textPrimary = HelvetTheme.inkPrimary
    public static let textSecondary = HelvetTheme.inkSecondary
    public static let textMuted = HelvetTheme.inkTertiary
    public static let border = HelvetTheme.hairline
    public static let borderActive = HelvetTheme.inkPrimary
}

// MARK: - Helvet 2.0 Borderless Warm Stone Tonal Tile Modifier
public struct PolarCardModifier: ViewModifier {
    var cornerRadius: CGFloat = HelvetTheme.radiusCard

    public func body(content: Content) -> some View {
        content
            .background(HelvetTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Helvet 2.0 Micro-Dot Status Pill (Borderless Warm Stone)
public enum HelvetStatusKind {
    case positive, warning, critical, info

    public var dotColor: Color {
        switch self {
        case .positive: return HelvetTheme.positive
        case .warning:  return HelvetTheme.warning
        case .critical: return HelvetTheme.critical
        case .info:     return HelvetTheme.info
        }
    }
}

public struct HelvetStatusPill: View {
    public let label: String
    public let kind: HelvetStatusKind
    public let onSurfaceBackground: Bool

    public init(_ label: String, kind: HelvetStatusKind = .info, onSurfaceBackground: Bool = false) {
        self.label = label
        self.kind = kind
        self.onSurfaceBackground = onSurfaceBackground
    }

    public var body: some View {
        HStack(spacing: 6) {
            MicroDot(kind.dotColor)
            Text(label)
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(kind == .critical ? HelvetTheme.critical : HelvetTheme.inkPrimary)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(
            kind == .critical
                ? HelvetTheme.critical.opacity(0.10)
                : (onSurfaceBackground ? HelvetTheme.canvas : HelvetTheme.surface),
            in: Capsule()
        )
    }
}

// MARK: - Legacy Button Style Aliases (Upgraded to Helvet 2.0 Capsule + Disabled Dimming)
public typealias HelvetPrimaryButtonStyle = PolarPrimaryButtonStyle
public typealias HelvetSecondaryButtonStyle = PolarSecondaryButtonStyle

public extension View {
    func polarCard(cornerRadius: CGFloat = HelvetTheme.radiusCard) -> some View {
        modifier(PolarCardModifier(cornerRadius: cornerRadius))
    }

    func formatTime(seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        } else {
            return String(format: "%d:%02d", m, s)
        }
    }

    func cleanHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression, range: nil)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
