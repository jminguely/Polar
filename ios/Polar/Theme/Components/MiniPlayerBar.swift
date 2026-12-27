import SwiftUI
import SwiftData

/// Helvet 2.0 adaptive warm-stone floating mini-player bar with seamless cross-device Handoff.
/// Uses full-height flush-left square artwork (inheriting the bar's 20pt left corners
/// with a crisp straight vertical right edge), the unified active accent, SF Pro Rounded titles,
/// and solid SF Symbols.
public struct MiniPlayerBar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Bindable var audioManager = AudioManager.shared
    @Bindable var playbackSync = PlaybackSyncManager.shared
    @Binding var showFullPlayer: Bool

    private let barHeight: CGFloat = 64

    public init(showFullPlayer: Binding<Bool>) {
        self._showFullPlayer = showFullPlayer
    }

    public var body: some View {
        VStack(spacing: 8) {
            // Case 1: Local audio is actively playing, AND another device also has an active remote session
            if audioManager.isPlaying, let remote = playbackSync.remoteSession {
                compactRemoteBanner(remote)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Case 2: Nothing playing locally and another device has a live/recent session -> show Handoff Bar
            if !audioManager.isPlaying, let remote = playbackSync.remoteSession {
                remoteHandoffBar(remote)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let episode = audioManager.currentEpisode {
                localMiniPlayerBar(episode)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.28, bounce: 0.08), value: playbackSync.remoteSession?.id)
        .animation(.spring(duration: 0.28, bounce: 0.08), value: audioManager.currentEpisode?.episodeGuid)
    }

    // MARK: - Local Active / Paused Mini-Player Bar

    private func localMiniPlayerBar(_ episode: PlayableEpisode) -> some View {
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("helvet.miniplayer.bar")
    }

    // MARK: - Cross-Device Remote Playback Handoff Bar

    private func remoteHandoffBar(_ remote: RemotePlaybackSession) -> some View {
        TimelineView(.periodic(from: .now, by: remote.isPlaying ? 1.0 : 60.0)) { context in
            let livePos = remote.estimatedPosition(at: context.date)
            let progress: Double = {
                guard let dur = remote.durationSecs, dur > 0 else { return 0 }
                return max(0, min(1, livePos / Double(dur)))
            }()

            HStack(spacing: 0) {
                AsyncArtworkView(urlString: remote.podcastArtworkUrl, size: barHeight, cornerRadius: 0)

                VStack(spacing: 0) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle()
                                .fill(HelvetTheme.surfaceSubtle)
                            Rectangle()
                                .fill(HelvetTheme.accent)
                                .frame(width: geo.size.width * CGFloat(progress))
                        }
                    }
                    .frame(height: 3)

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(remote.episodeTitle)
                                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                                .lineLimit(1)

                            HStack(spacing: 5) {
                                if remote.isPlaying {
                                    MicroDot(HelvetTheme.accent, size: 5)
                                }
                                Image(systemName: remote.deviceSymbol)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(remote.isPlaying ? HelvetTheme.accent : HelvetTheme.inkSecondary)

                                Text(remote.statusText)
                                    .font(.system(.caption, design: .rounded, weight: .medium))
                                    .foregroundStyle(remote.isPlaying ? HelvetTheme.accent : HelvetTheme.inkSecondary)
                                    .lineLimit(1)

                                if livePos > 5 {
                                    Text("·")
                                        .foregroundStyle(HelvetTheme.inkTertiary)
                                    Text(formatTime(seconds: Int(livePos)))
                                        .font(.caption.weight(.medium))
                                        .monospacedDigit()
                                        .foregroundStyle(HelvetTheme.inkTertiary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        // 1-Tap "Listen Here" Handoff CTA
                        Button {
                            Task {
                                await playbackSync.transferPlaybackHere(modelContext: modelContext)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if playbackSync.isTransferring {
                                    ProgressView()
                                        .tint(HelvetTheme.accentOnFill)
                                        .scaleEffect(0.7)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                Text("Listen Here")
                                    .font(.system(.caption, design: .rounded, weight: .bold))
                            }
                            .foregroundStyle(HelvetTheme.accentOnFill)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(HelvetTheme.accentFill, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(playbackSync.isTransferring)
                        .accessibilityIdentifier("helvet.handoff.listenHere")

                        if !remote.isPlaying {
                            Button {
                                playbackSync.dismissRemoteSession()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                                    .frame(width: 26, height: 26)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Dismiss remote session")
                        }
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
            .accessibilityIdentifier("helvet.handoff.bar")
        }
    }

    private func compactRemoteBanner(_ remote: RemotePlaybackSession) -> some View {
        HStack(spacing: 8) {
            MicroDot(HelvetTheme.accent, size: 6)
            Image(systemName: remote.deviceSymbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(HelvetTheme.accent)
            Text(remote.statusText)
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .foregroundStyle(HelvetTheme.inkPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                Task {
                    await playbackSync.transferPlaybackHere(modelContext: modelContext)
                }
            } label: {
                Text("Listen Here")
                    .font(.system(.caption2, design: .rounded, weight: .bold))
                    .foregroundStyle(HelvetTheme.accentOnFill)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(HelvetTheme.accentFill, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(HelvetTheme.surface, in: Capsule())
        .shadow(
            color: colorScheme == .light ? Color.black.opacity(0.06) : Color.black.opacity(0.35),
            radius: 10,
            x: 0,
            y: 2
        )
        .padding(.horizontal, 18)
    }
}
