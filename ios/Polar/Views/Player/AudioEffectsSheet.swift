import SwiftUI

public struct AudioEffectsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var effectsManager = AudioEffectsManager.shared

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Smart Speed")
                                    .font(.system(.headline, design: .rounded, weight: .bold))
                                    .foregroundStyle(HelvetTheme.inkPrimary)
                                Text("Shortens silence and pauses dynamically without altering pitch or vocal tone.")
                                    .font(.subheadline)
                                    .foregroundStyle(HelvetTheme.inkSecondary)
                            }
                            Spacer()
                            Toggle("", isOn: $effectsManager.isSilenceTrimmingEnabled)
                                .tint(HelvetTheme.accent)
                                .labelsHidden()
                        }
                        .padding(18)
                        .polarCard(cornerRadius: HelvetTheme.radiusCard)

                        HStack(spacing: 8) {
                            Image(systemName: "bolt.fill")
                                .font(.caption)
                                .foregroundStyle(HelvetTheme.accent)
                            Text("Total time saved: \(effectsManager.formattedTimeSaved)")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(HelvetTheme.inkSecondary)
                        }
                        .padding(.horizontal, 6)
                    }

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Voice Boost")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Text("Enhances vocal clarity and normalizes volume levels so quiet speakers stay clear.")
                                .font(.subheadline)
                                .foregroundStyle(HelvetTheme.inkSecondary)
                        }
                        Spacer()
                        Toggle("", isOn: $effectsManager.isVoiceBoostEnabled)
                            .tint(HelvetTheme.accent)
                            .labelsHidden()
                    }
                    .padding(18)
                    .polarCard(cornerRadius: HelvetTheme.radiusCard)
                }
                .padding(20)
            }
            .background(HelvetTheme.canvas.ignoresSafeArea())
            .navigationTitle("Audio Effects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.system(.callout, design: .rounded, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                }
            }
        }
    }
}
