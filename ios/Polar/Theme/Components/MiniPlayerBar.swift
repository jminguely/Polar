import SwiftUI

/// Helvet 2.0 adaptive warm-stone floating mini-player bar.
/// Uses full-height flush-left square artwork (inheriting the bar's 20pt left corners
/// with a crisp straight vertical right edge), the unified active accent, SF Pro Rounded titles,
/// and solid SF Symbols.
public struct MiniPlayerBar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var audioManager = AudioManager.shared
    @Binding var showFullPlayer: Bool

    private let barHeight: CGFloat = 64

    public init(showFullPlayer: Binding<Bool>) {
        self._showFullPlayer = showFullPlayer
    }

    public var body: some View {
        if let episode = audioManager.currentEpisode {
            HStack(spacing: 0) {
                // Full-height, flush-left artwork: inherits 20pt top-left & bottom-left radius
                // from the outer clipShape while maintaining a straight vertical right edge.
                Button {
                    showFullPlayer = true
                } label: {
                    AsyncArtworkView(urlString: episode.podcastArtworkUrl, size: barHeight, cornerRadius: 0)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Now Playing")

                // Right panel: precision progress hairline on top + episode info & playback controls
                VStack(spacing: 0) {
                    GeometryReader { geo in
                        let progress = audioManager.duration > 0 ? (audioManager.currentTime / audioManager.duration) : 0
                        ZStack(alignment: .leading) {
                            Rectangle()
                                .fill(HelvetTheme.surfaceSubtle)
                            Rectangle()
                                .fill(HelvetTheme.accent)
                                .frame(width: geo.size.width * CGFloat(max(0, min(1, progress))))
                        }
                    }
                    .frame(height: 3)

                    HStack(spacing: 8) {
                        Button {
                            showFullPlayer = true
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(episode.episodeTitle)
                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                    .foregroundStyle(HelvetTheme.inkPrimary)
                                    .lineLimit(1)

                                HStack(spacing: 5) {
                                    if let plTitle = PlaylistManager.shared.activePlaylistTitle {
                                        MicroDot(HelvetTheme.accent, size: 5)
                                        Text(plTitle)
                                            .font(.system(.caption2, design: .rounded, weight: .semibold))
                                            .foregroundStyle(HelvetTheme.accent)
                                            .lineLimit(1)
                                        Text("·")
                                            .font(.caption2.bold())
                                            .foregroundStyle(HelvetTheme.inkTertiary)
                                    }
                                    Text(episode.podcastTitle)
                                        .font(.caption)
                                        .foregroundStyle(HelvetTheme.inkSecondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("helvet.miniplayer.open")

                        // Quick Skip Backward 15s
                        Button {
                            audioManager.skipBackward(seconds: 15)
                        } label: {
                            Image(systemName: "gobackward.15")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkSecondary)
                                .frame(width: 34, height: 34)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Skip backward 15 seconds")

                        // Unified Accent Play / Pause Button
                        Button {
                            audioManager.togglePlayPause()
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(HelvetTheme.accentFill)
                                    .frame(width: 38, height: 38)

                                if audioManager.isLoading {
                                    ProgressView()
                                        .tint(HelvetTheme.accentOnFill)
                                        .scaleEffect(0.7)
                                } else {
                                    Image(systemName: audioManager.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(HelvetTheme.accentOnFill)
                                        .offset(x: audioManager.isPlaying ? 0 : 1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(audioManager.isPlaying ? "Pause" : "Play")
                        .accessibilityIdentifier("helvet.miniplayer.playPause")

                        // Quick Skip Forward 30s
                        Button {
                            audioManager.skipForward(seconds: 30)
                        } label: {
                            Image(systemName: "goforward.30")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkSecondary)
                                .frame(width: 34, height: 34)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Skip forward 30 seconds")
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 10)
                    .frame(maxHeight: .infinity)
                }
            }
            .frame(height: barHeight)
            .background(HelvetTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: HelvetTheme.radiusCard, style: .continuous))
            .shadow(
                color: colorScheme == .light ? Color.black.opacity(0.08) : Color.black.opacity(0.45),
                radius: 16,
                x: 0,
                y: 4
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .onTapGesture {
                showFullPlayer = true
            }
            .accessibilityIdentifier("helvet.miniplayer.bar")
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
