// Helvet 2.0 monochrome chassis (pure white Light #FFFFFF / deep obsidian Dark #0B0B0C,
// warm stone borderless tonal surfaces #F5F4F1 / #19191B, 20pt radius, SF Pro Rounded display voice)
// + Alpine Cobalt default accent unified dynamically with the active podcast artwork accent.
// Token source: ~/Dev/helvet/tokens/tokens.json

import SwiftUI
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Adaptive precision accent with WCAG AA-calibrated Light/Dark ink, solid CTA fill, hover, and on-fill ink.
public struct PolarAccent: Equatable, Sendable {
    public let lightRGB: (Double, Double, Double)
    public let darkRGB: (Double, Double, Double)
    public let fillLightRGB: (Double, Double, Double)
    public let fillDarkRGB: (Double, Double, Double)
    public let hoverLightRGB: (Double, Double, Double)
    public let hoverDarkRGB: (Double, Double, Double)
    public let onFillIsDark: Bool

    public init(
        light: (Double, Double, Double),
        dark: (Double, Double, Double),
        fillLight: (Double, Double, Double),
        fillDark: (Double, Double, Double),
        hoverLight: (Double, Double, Double),
        hoverDark: (Double, Double, Double),
        onFillIsDark: Bool
    ) {
        self.lightRGB = light
        self.darkRGB = dark
        self.fillLightRGB = fillLight
        self.fillDarkRGB = fillDark
        self.hoverLightRGB = hoverLight
        self.hoverDarkRGB = hoverDark
        self.onFillIsDark = onFillIsDark
    }

    public static func == (lhs: PolarAccent, rhs: PolarAccent) -> Bool {
        lhs.lightRGB == rhs.lightRGB &&
        lhs.darkRGB == rhs.darkRGB &&
        lhs.fillLightRGB == rhs.fillLightRGB &&
        lhs.fillDarkRGB == rhs.fillDarkRGB &&
        lhs.onFillIsDark == rhs.onFillIsDark
    }

    public var color: Color {
        .helvetAdaptive(light: lightRGB, dark: darkRGB)
    }

    public var fill: Color {
        .helvetAdaptive(light: fillLightRGB, dark: fillDarkRGB)
    }

    public var hover: Color {
        .helvetAdaptive(light: hoverLightRGB, dark: hoverDarkRGB)
    }

    public var onFill: Color {
        onFillIsDark
            ? Color(red: 0.086, green: 0.086, blue: 0.078) // #161614 warm charcoal
            : Color.white
    }

    /// Polar's registered studio precision accent: Alpine Cobalt (WCAG AA/AAA verified, white on-fill ink).
    public static let polarCobalt = PolarAccent(
        light: (0.122, 0.337, 0.722),      // #1F56B8 (>=6.8:1 on #FFFFFF & >=6.2:1 on #F5F4F1)
        dark: (0.357, 0.573, 0.961),       // #5B92F5 (>=6.4:1 on #0B0B0C & >=5.7:1 on #19191B)
        fillLight: (0.122, 0.337, 0.722),  // #1F56B8
        fillDark: (0.122, 0.337, 0.722),   // #1F56B8
        hoverLight: (0.098, 0.278, 0.600), // #194799
        hoverDark: (0.157, 0.392, 0.800),  // #2864CC
        onFillIsDark: false                // #FFFFFF on #1F56B8 (~6.81:1 AA/AAA)
    )

    /// Legacy alias kept during migration.
    public static let polarCyan = polarCobalt
}

public enum HelvetAccent: String, CaseIterable, Sendable {
    case vermilion  // Swiss Vermilion
    case cobalt     // Alpine Cobalt
    case sky        // Alpine Sky
    case emerald    // Glacier Emerald
    case amber      // Signal Ochre
    case plum       // Graphite Plum
    case terracotta // Kiln Terracotta

    public var resolved: PolarAccent {
        switch self {
        case .vermilion:
            return PolarAccent(
                light: (0.839, 0.231, 0.133), dark: (0.949, 0.341, 0.239),
                fillLight: (0.839, 0.231, 0.133), fillDark: (0.839, 0.231, 0.133),
                hoverLight: (0.749, 0.196, 0.106), hoverDark: (0.788, 0.204, 0.110),
                onFillIsDark: false
            )
        case .cobalt:
            return PolarAccent(
                light: (0.122, 0.337, 0.722), dark: (0.357, 0.573, 0.961),
                fillLight: (0.122, 0.337, 0.722), fillDark: (0.122, 0.337, 0.722),
                hoverLight: (0.098, 0.278, 0.600), hoverDark: (0.157, 0.392, 0.800),
                onFillIsDark: false
            )
        case .emerald:
            return PolarAccent(
                light: (0.082, 0.478, 0.294), dark: (0.204, 0.780, 0.482),
                fillLight: (0.082, 0.478, 0.294), fillDark: (0.082, 0.478, 0.294),
                hoverLight: (0.067, 0.396, 0.243), hoverDark: (0.106, 0.561, 0.349),
                onFillIsDark: false
            )
        case .amber:
            return PolarAccent(
                light: (0.659, 0.365, 0.000), dark: (0.941, 0.639, 0.169),
                fillLight: (0.659, 0.365, 0.000), fillDark: (0.659, 0.365, 0.000),
                hoverLight: (0.549, 0.302, 0.000), hoverDark: (0.761, 0.420, 0.000),
                onFillIsDark: false
            )
        case .plum:
            return PolarAccent(
                light: (0.494, 0.227, 0.949), dark: (0.655, 0.545, 0.980),
                fillLight: (0.427, 0.157, 0.851), fillDark: (0.427, 0.157, 0.851),
                hoverLight: (0.357, 0.129, 0.714), hoverDark: (0.486, 0.227, 0.929),
                onFillIsDark: false
            )
        case .sky:
            return PolarAccent(
                light: (0.059, 0.431, 0.651), dark: (0.392, 0.749, 0.949),
                fillLight: (0.059, 0.431, 0.651), fillDark: (0.059, 0.431, 0.651),
                hoverLight: (0.043, 0.337, 0.514), hoverDark: (0.071, 0.471, 0.710),
                onFillIsDark: false
            )
        case .terracotta:
            return PolarAccent(
                light: (0.698, 0.290, 0.141), dark: (0.910, 0.510, 0.353),
                fillLight: (0.698, 0.290, 0.141), fillDark: (0.698, 0.290, 0.141),
                hoverLight: (0.588, 0.239, 0.110), hoverDark: (0.769, 0.333, 0.169),
                onFillIsDark: false
            )
        }
    }

    public var color: Color { resolved.color }
    public var fill: Color { resolved.fill }
    public var hover: Color { resolved.hover }
    public var onFill: Color { resolved.onFill }
}

/// Reactive single-accent source for Polar:
/// Uses the active podcast's WCAG-calibrated artwork accent when available,
/// falling back cleanly to Polar's default Alpine Cobalt (`HelvetTheme.appAccent`).
@Observable
public final class PolarAccentStore {
    public static let shared = PolarAccentStore()

    public var podcastAccent: PolarAccent? = nil

    public var effectiveAccent: PolarAccent {
        podcastAccent ?? HelvetTheme.appAccent.resolved
    }

    private init() {}

    @MainActor
    public func setPodcastAccent(_ accent: PolarAccent?) {
        guard podcastAccent != accent else { return }
        podcastAccent = accent
    }
}

/// Helvet 2.0 monochrome chassis + unified Polar precision accent.
public enum HelvetTheme {
    public static var appAccent: HelvetAccent = .cobalt

    /// Active unified accent (podcast artwork accent if available, otherwise Alpine Cobalt).
    public static var accent: Color { PolarAccentStore.shared.effectiveAccent.color }
    public static var accentFill: Color { PolarAccentStore.shared.effectiveAccent.fill }
    public static var accentHover: Color { PolarAccentStore.shared.effectiveAccent.hover }
    public static var accentOnFill: Color { PolarAccentStore.shared.effectiveAccent.onFill }

    // MARK: - Adaptive Monochrome Chassis (Helvet 2.0 — Pure White / Obsidian + Warm Stone)

    /// Whisper-quiet warm stone desktop navigation rail / sidebar chrome
    public static let rail = Color.helvetAdaptive(
        light: (0.980, 0.976, 0.969), // #FAF9F7
        dark: (0.067, 0.067, 0.075)   // #111113
    )

    /// Pure white / deep obsidian primary workspace canvas
    public static let canvas = Color.helvetAdaptive(
        light: (1.000, 1.000, 1.000), // #FFFFFF
        dark: (0.043, 0.043, 0.047)   // #0B0B0C
    )

    /// Warm matte paper borderless tonal tiles, stat blocks, content cards, secondary capsules
    public static let surface = Color.helvetAdaptive(
        light: (0.961, 0.957, 0.945), // #F5F4F1
        dark: (0.098, 0.098, 0.106)   // #19191B
    )

    /// Pressed / hover / subtle recessed tonal fills
    public static let surfaceSubtle = Color.helvetAdaptive(
        light: (0.925, 0.918, 0.898), // #ECEAE5
        dark: (0.137, 0.137, 0.149)   // #232326
    )

    /// Active navigation rail capsule (elevated monochrome)
    public static let selection = Color.helvetAdaptive(
        light: (1.000, 1.000, 1.000), // #FFFFFF
        dark: (0.137, 0.137, 0.149)   // #232326
    )

    /// Selected row fill inside list panes
    public static let listSelection = Color.helvetAdaptive(
        light: (0.961, 0.957, 0.945), // #F5F4F1
        dark: (0.110, 0.110, 0.122)   // #1C1C1F
    )

    /// Ultra-quiet structural pane & inset dividers (never card outlines)
    public static let hairline = Color.helvetAdaptive(
        light: (0.933, 0.925, 0.910), // #EEECE8
        dark: (0.141, 0.141, 0.157)   // #242428
    )

    /// Warm charcoal primary headings, body copy, tabular figures, monochrome links
    public static let inkPrimary = Color.helvetAdaptive(
        light: (0.086, 0.086, 0.078), // #161614
        dark: (0.961, 0.957, 0.945)   // #F5F4F1
    )

    /// Secondary labels, metadata, captions
    public static let inkSecondary = Color.helvetAdaptive(
        light: (0.384, 0.380, 0.365), // #62615D
        dark: (0.620, 0.616, 0.596)   // #9E9D98
    )

    /// Quiet dates, section labels, chevrons (>=4.6:1 AA)
    public static let inkTertiary = Color.helvetAdaptive(
        light: (0.459, 0.455, 0.435), // #75746F
        dark: (0.522, 0.518, 0.498)   // #85847F
    )

    // MARK: - Restrained Semantic Micro-Indicators

    /// 6pt micro-indicator on Completed/Subscribed, positive deltas
    public static let positive = Color.helvetAdaptive(
        light: (0.086, 0.541, 0.322), // #168A52
        dark: (0.204, 0.780, 0.482)   // #34C77B
    )

    /// 6pt micro-indicator on Pending/Skipped/Needs Review
    public static let warning = Color.helvetAdaptive(
        light: (0.604, 0.357, 0.000), // #9A5B00
        dark: (0.898, 0.627, 0.141)   // #E5A024
    )

    /// Destructive actions, Overdue / Error states
    public static let critical = Color.helvetAdaptive(
        light: (0.839, 0.231, 0.133), // #D63B22
        dark: (0.949, 0.341, 0.239)   // #F2573D
    )

    /// Warm stone slate for neutral-active states (zero system blue)
    public static let info = Color.helvetAdaptive(
        light: (0.384, 0.380, 0.365), // #62615D
        dark: (0.620, 0.616, 0.596)   // #9E9D98
    )

    // MARK: - Helvet 2.0 Layout & Geometry Metrics

    public static let railWidth: CGFloat = 224
    public static let radiusCard: CGFloat = 20
    public static let radiusControl: CGFloat = 14
    public static let radiusCompact: CGFloat = 10
    public static let hairlineWidth: CGFloat = 1
    public static let statusDotSize: CGFloat = 6
    public static let railDotSize: CGFloat = 6

    #if targetEnvironment(macCatalyst)
    public static let primaryButtonHeight: CGFloat = 42
    public static let minButtonHeight: CGFloat = 36
    public static let minIconButtonSize: CGFloat = 34
    #else
    public static let primaryButtonHeight: CGFloat = 50
    public static let minButtonHeight: CGFloat = 44
    public static let minIconButtonSize: CGFloat = 44
    #endif
}

public extension Color {
    static func helvetAdaptive(
        light: (Double, Double, Double),
        dark: (Double, Double, Double)
    ) -> Color {
        #if os(macOS)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #elseif canImport(UIKit)
        return Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #else
        return Color(red: light.0, green: light.1, blue: light.2)
        #endif
    }
}

// MARK: - Helvet 2.0 Borderless Capsule & Circular Button Grammar

public struct PolarPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.callout, design: .rounded, weight: .semibold))
            .foregroundStyle(HelvetTheme.accentOnFill)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .frame(minHeight: HelvetTheme.primaryButtonHeight)
            .background(
                configuration.isPressed ? HelvetTheme.accentHover : HelvetTheme.accentFill,
                in: Capsule()
            )
            .opacity(isEnabled ? 1.0 : 0.42)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct PolarSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    public let onSurfaceBackground: Bool

    public init(onSurfaceBackground: Bool = false) {
        self.onSurfaceBackground = onSurfaceBackground
    }

    public func makeBody(configuration: Configuration) -> some View {
        let baseFill = onSurfaceBackground ? HelvetTheme.canvas : HelvetTheme.surface
        let pressedFill = onSurfaceBackground ? HelvetTheme.surfaceSubtle : HelvetTheme.surfaceSubtle
        return configuration.label
            .font(.system(.callout, design: .rounded, weight: .semibold))
            .foregroundStyle(HelvetTheme.inkPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(minHeight: HelvetTheme.minButtonHeight)
            .background(
                configuration.isPressed ? pressedFill : baseFill,
                in: Capsule()
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct PolarIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    public let size: CGFloat
    public let onSurfaceBackground: Bool

    public init(size: CGFloat = 40, onSurfaceBackground: Bool = false) {
        self.size = size
        self.onSurfaceBackground = onSurfaceBackground
    }

    public func makeBody(configuration: Configuration) -> some View {
        let baseFill = onSurfaceBackground ? HelvetTheme.canvas : HelvetTheme.surface
        return configuration.label
            .font(.system(.callout, design: .rounded, weight: .semibold))
            .foregroundStyle(HelvetTheme.inkPrimary)
            .frame(width: size, height: size)
            .background(
                configuration.isPressed ? HelvetTheme.surfaceSubtle : baseFill,
                in: Circle()
            )
            .opacity(isEnabled ? 1.0 : 0.42)
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct PolarGhostButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.callout, design: .rounded, weight: .medium))
            .foregroundStyle(HelvetTheme.inkSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(minHeight: HelvetTheme.minButtonHeight)
            .background(
                configuration.isPressed ? HelvetTheme.surface : .clear,
                in: Capsule()
            )
            .opacity(isEnabled ? 1.0 : 0.45)
    }
}

public extension ButtonStyle where Self == PolarPrimaryButtonStyle {
    static var polarPrimary: PolarPrimaryButtonStyle { PolarPrimaryButtonStyle() }
}

public extension ButtonStyle where Self == PolarSecondaryButtonStyle {
    static var polarSecondary: PolarSecondaryButtonStyle { PolarSecondaryButtonStyle() }
    static var polarSecondaryOnSurface: PolarSecondaryButtonStyle { PolarSecondaryButtonStyle(onSurfaceBackground: true) }
}

public extension ButtonStyle where Self == PolarIconButtonStyle {
    static var polarIcon: PolarIconButtonStyle { PolarIconButtonStyle() }
}

public extension ButtonStyle where Self == PolarGhostButtonStyle {
    static var polarGhost: PolarGhostButtonStyle { PolarGhostButtonStyle() }
}

// MARK: - Custom Soft Capsule Switcher (Replaces System UISegmentedControl)

public struct HelvetPillSwitcher<Option: Hashable>: View {
    public struct Item: Identifiable {
        public let value: Option
        public let label: String
        public let accessibilityID: String?
        public var id: Option { value }

        public init(value: Option, label: String, accessibilityID: String? = nil) {
            self.value = value
            self.label = label
            self.accessibilityID = accessibilityID
        }
    }

    @Binding public var selection: Option
    public let items: [Item]
    public let onSurfaceBackground: Bool

    @Environment(\.colorScheme) private var colorScheme

    public init(
        selection: Binding<Option>,
        items: [Item],
        onSurfaceBackground: Bool = false
    ) {
        _selection = selection
        self.items = items
        self.onSurfaceBackground = onSurfaceBackground
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(items) { item in
                let isSelected = selection == item.value
                Button {
                    withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
                        selection = item.value
                    }
                } label: {
                    Text(item.label)
                        .font(.system(.subheadline, design: .rounded, weight: isSelected ? .semibold : .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(isSelected ? HelvetTheme.inkPrimary : HelvetTheme.inkSecondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(
                            isSelected ? HelvetTheme.canvas : Color.clear,
                            in: Capsule()
                        )
                        .shadow(
                            color: (isSelected && colorScheme == .light) ? Color.black.opacity(0.06) : .clear,
                            radius: 4,
                            x: 0,
                            y: 1
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(item.accessibilityID ?? item.label)
            }
        }
        .padding(4)
        .background(
            onSurfaceBackground ? HelvetTheme.surfaceSubtle : HelvetTheme.surface,
            in: Capsule()
        )
    }
}

// MARK: - Single-Row Editorial Root Header (iOS / iPadOS — Zero Dead Large-Title Void)

public struct HelvetRootHeader<Trailing: View>: View {
    public let title: String
    public let trailing: Trailing

    public init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title)
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .tracking(-0.5)
                .foregroundStyle(HelvetTheme.inkPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer(minLength: 8)

            trailing
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(HelvetTheme.canvas)
    }
}

public extension HelvetRootHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        self.trailing = EmptyView()
    }
}

// MARK: - Compact Warm Stone Stat Tile (Helvet 2.0 — Borderless 20pt Radius, maxWidth 112pt)

public struct HelvetStatTile: View {
    public let icon: String
    public let value: String
    public let label: String
    public let accentDot: Color?

    public init(icon: String, value: String, label: String, accentDot: Color? = nil) {
        self.icon = icon
        self.value = value
        self.label = label
        self.accentDot = accentDot
    }

    public var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .symbolVariant(.fill)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                if let accentDot {
                    MicroDot(accentDot, size: 5.5)
                }
            }

            Text(value)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(HelvetTheme.inkPrimary)

            Text(label)
                .font(.system(.caption2, design: .rounded, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(HelvetTheme.inkSecondary)
        }
        .frame(maxWidth: 112, minHeight: 88)
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .background(HelvetTheme.surface, in: RoundedRectangle(cornerRadius: HelvetTheme.radiusCard, style: .continuous))
    }
}

// MARK: - Micro-Dot, Status Pill & Polar Brand Mark

public struct MicroDot: View {
    public let color: Color
    public let size: CGFloat

    public init(_ color: Color, size: CGFloat = HelvetTheme.statusDotSize) {
        self.color = color
        self.size = size
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

public struct MicroDotPill: View {
    public let color: Color
    public let label: String
    public let onSurfaceBackground: Bool

    public init(_ color: Color, label: String, onSurfaceBackground: Bool = false) {
        self.color = color
        self.label = label
        self.onSurfaceBackground = onSurfaceBackground
    }

    public var body: some View {
        HStack(spacing: 6) {
            MicroDot(color)
            Text(label)
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(HelvetTheme.inkPrimary)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(onSurfaceBackground ? HelvetTheme.canvas : HelvetTheme.surface, in: Capsule())
    }
}

/// Geometric Polar radio-signal brand mark (monochrome Swiss waves + active precision accent core).
public struct PolarBrandMark: View {
    public let size: CGFloat
    public let showAccentCore: Bool

    public init(size: CGFloat = 22, showAccentCore: Bool = true) {
        self.size = size
        self.showAccentCore = showAccentCore
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height)
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            let stroke = max(1.5, s * 0.095)
            let ink = HelvetTheme.inkPrimary

            // Outer concentric arc pair
            let outerR = s * 0.42
            for (start, end) in [(Angle.degrees(-45), Angle.degrees(45)), (Angle.degrees(135), Angle.degrees(225))] {
                var p = Path()
                p.addArc(center: center, radius: outerR, startAngle: start, endAngle: end, clockwise: false)
                context.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
            }

            // Inner concentric arc pair
            let innerR = s * 0.26
            for (start, end) in [(Angle.degrees(-42), Angle.degrees(42)), (Angle.degrees(138), Angle.degrees(222))] {
                var p = Path()
                p.addArc(center: center, radius: innerR, startAngle: start, endAngle: end, clockwise: false)
                context.stroke(p, with: .color(ink.opacity(0.65)), style: StrokeStyle(lineWidth: stroke * 0.9, lineCap: .round))
            }

            // Center precision dot
            let dotR = s * 0.125
            let dotRect = CGRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2)
            context.fill(Path(ellipseIn: dotRect), with: .color(showAccentCore ? HelvetTheme.accent : ink))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
