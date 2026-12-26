import SwiftUI

public struct SleepTimerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var timerManager = SleepTimerManager.shared

    let presets = [15, 30, 45, 60]

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if timerManager.isActive {
                        VStack(spacing: 10) {
                            Text(timerManager.formattedRemainingTime)
                                .font(.system(size: 40, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(HelvetTheme.inkPrimary)

                            Button(role: .destructive) {
                                timerManager.cancelTimer()
                            } label: {
                                Label("Turn Off Timer", systemImage: "xmark.circle.fill")
                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                    .foregroundStyle(HelvetTheme.critical)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(HelvetTheme.critical.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .polarCard(cornerRadius: HelvetTheme.radiusCard)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Duration")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .foregroundStyle(HelvetTheme.inkPrimary)

                        VStack(spacing: 8) {
                            ForEach(presets, id: \.self) { minutes in
                                Button {
                                    timerManager.setTimer(minutes: minutes)
                                    dismiss()
                                } label: {
                                    HStack {
                                        Text("\(minutes) Minutes")
                                            .font(.system(.body, design: .rounded, weight: .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(HelvetTheme.inkPrimary)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(HelvetTheme.inkTertiary)
                                    }
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 16)
                                    .polarCard(cornerRadius: HelvetTheme.radiusCard)
                                }
                                .buttonStyle(.plain)
                            }

                            Button {
                                timerManager.setEndOfEpisode()
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("End of Current Episode")
                                            .font(.system(.body, design: .rounded, weight: .semibold))
                                            .foregroundStyle(HelvetTheme.inkPrimary)
                                        Text("Pauses as soon as this episode finishes")
                                            .font(.caption)
                                            .foregroundStyle(HelvetTheme.inkSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "flag.checkered")
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(HelvetTheme.accent)
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 15)
                                .polarCard(cornerRadius: HelvetTheme.radiusCard)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 12) {
                        Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                            .font(.title3)
                            .foregroundStyle(HelvetTheme.accent)

                        Text("Gently shake your iPhone at night to extend by 15 minutes without turning on your screen.")
                            .font(.caption)
                            .foregroundStyle(HelvetTheme.inkSecondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .polarCard(cornerRadius: HelvetTheme.radiusCard)
                }
                .padding(20)
            }
            .background(HelvetTheme.canvas.ignoresSafeArea())
            .navigationTitle("Sleep Timer")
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
