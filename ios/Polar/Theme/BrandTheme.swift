import SwiftUI

/// Adaptive Helvet Studio design bridge for Polar (iOS & macOS Catalyst).
/// All surfaces, hairlines, inks, and the Glacier Emerald precision accent
/// delegate directly to `HelvetTheme` (`tokens/tokens.json`).
public enum BrandTheme {
    // MARK: - Adaptive Monochrome Chassis
    public static let bgPrimary = HelvetTheme.canvas
    public static let bgSecondary = HelvetTheme.surfaceSubtle
    public static let bgCard = HelvetTheme.surface
    public static let bgCardHover = HelvetTheme.listSelection

    // Brand Identity Tokens (Glacier Emerald precision accent)
    public static let alabaster = HelvetTheme.inkPrimary
    public static let cyan = HelvetTheme.accent
    public static let accentFill = HelvetTheme.accentFill
    public static let blue = HelvetTheme.info
    public static let purple = HelvetTheme.info
    public static let indigo = HelvetTheme.info

    // Restrained Semantic Micro-Indicators
    public static let emerald = HelvetTheme.positive
    public static let amber = HelvetTheme.warning
    public static let rose = HelvetTheme.critical

    // Flat precision fills (replaces legacy decorative gradients)
    public static var brandGradient: Color { HelvetTheme.accentFill }
    public static var cardGradient: Color { HelvetTheme.surface }

    // Ink & Hairline Hierarchy
    public static let textPrimary = HelvetTheme.inkPrimary
    public static let textSecondary = HelvetTheme.inkSecondary
    public static let textMuted = HelvetTheme.inkTertiary
    public static let border = HelvetTheme.hairline
    public static let borderActive = HelvetTheme.inkPrimary
}

// MARK: - Helvet Card Modifier (Adaptive Light/Dark)
public struct PolarCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var isInteractive: Bool = false
    var cornerRadius: CGFloat = HelvetTheme.radiusCard

    public func body(content: Content) -> some View {
        content
            .background(HelvetTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
            )
            .shadow(
                color: colorScheme == .light ? Color.black.opacity(0.035) : .clear,
                radius: 8,
                x: 0,
                y: 2
            )
    }
}

// MARK: - Helvet Micro-Dot Status Pill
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

    public init(_ label: String, kind: HelvetStatusKind = .info) {
        self.label = label
        self.kind = kind
    }

    public var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(kind.dotColor)
                .frame(width: HelvetTheme.statusDotSize, height: HelvetTheme.statusDotSize)
            Text(label)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(kind == .critical ? HelvetTheme.critical : HelvetTheme.inkPrimary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(kind == .critical ? HelvetTheme.critical.opacity(0.10) : HelvetTheme.surfaceSubtle)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(kind == .critical ? HelvetTheme.critical.opacity(0.28) : HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
        )
    }
}

// MARK: - 4-Tier Helvet Button Styles
public struct HelvetPrimaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(HelvetTheme.accentOnFill)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(configuration.isPressed ? HelvetTheme.accentHover : HelvetTheme.accentFill)
            .clipShape(RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct HelvetSecondaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(HelvetTheme.inkPrimary)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(configuration.isPressed ? HelvetTheme.surfaceSubtle : HelvetTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous)
                    .stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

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
