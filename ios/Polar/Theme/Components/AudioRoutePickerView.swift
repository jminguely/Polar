import SwiftUI
import AVKit

#if !targetEnvironment(macCatalyst)
/// Native iOS audio output route picker (`AVRoutePickerView`) allowing users to switch
/// seamlessly between iPhone/iPad speaker, connected Bluetooth/wired headphones, AirPods,
/// HomePod, and AirPlay 2 speakers.
public struct AudioRoutePickerButton: UIViewRepresentable {
    public var tintColor: UIColor
    public var activeTintColor: UIColor

    public init(tintColor: UIColor = .white, activeTintColor: UIColor = .systemCyan) {
        self.tintColor = tintColor
        self.activeTintColor = activeTintColor
    }

    public func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        picker.backgroundColor = .clear
        return picker
    }

    public func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}

/// Full-pill native `AVRoutePickerView` host so tapping anywhere on the pill opens the iOS
/// Audio Output / AirPlay route sheet (Speaker, Headphones/AirPods, HomePod, AirPlay).
private struct TappableRoutePickerOverlay: UIViewRepresentable {
    func makeUIView(context: Context) -> FullAreaRoutePickerView {
        let view = FullAreaRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = .clear
        view.activeTintColor = .clear
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: FullAreaRoutePickerView, context: Context) {}

    final class FullAreaRoutePickerView: AVRoutePickerView {
        override func layoutSubviews() {
            super.layoutSubviews()
            for subview in subviews where subview is UIButton {
                subview.frame = bounds
            }
        }
    }
}

/// Compact Helvet 2.0 audio output pill showing the live active output device
/// (e.g. AirPods Pro, iPhone Speaker, HomePod). Tapping anywhere on the pill opens
/// the native iOS Audio Output / AirPlay selector.
public struct AudioOutputRoutePill: View {
    @Bindable var audioManager = AudioManager.shared
    public var darkSurface: Bool

    public init(darkSurface: Bool = true) {
        self.darkSurface = darkSurface
    }

    public var body: some View {
        let activeColor: Color = darkSurface ? audioManager.currentPalette.accent : HelvetTheme.accent

        ZStack {
            HStack(spacing: 7) {
                Image(systemName: audioManager.currentOutputRouteSymbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(
                        audioManager.isExternalAudioOutput
                            ? activeColor
                            : (darkSurface ? Color.white.opacity(0.88) : HelvetTheme.inkPrimary)
                    )

                Text(audioManager.currentOutputRouteName)
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(
                        audioManager.isExternalAudioOutput
                            ? activeColor
                            : (darkSurface ? Color.white.opacity(0.90) : HelvetTheme.inkPrimary)
                    )
                    .lineLimit(1)

                Image(systemName: "airplayaudio")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(darkSurface ? Color.white.opacity(0.55) : HelvetTheme.inkTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                darkSurface ? Color.white.opacity(0.10) : HelvetTheme.surface,
                in: Capsule()
            )
            .allowsHitTesting(false)

            TappableRoutePickerOverlay()
        }
        .fixedSize()
        .accessibilityLabel("Audio Output: \(audioManager.currentOutputRouteName)")
        .accessibilityHint("Switch between headphones, speaker, or AirPlay devices")
        .accessibilityIdentifier("helvet.audio.routePill")
    }
}
#endif
