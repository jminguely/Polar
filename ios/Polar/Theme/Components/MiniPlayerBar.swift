import SwiftUI
import SwiftData

/// Helvet 2.0 adaptive warm-stone mini-player bar with seamless cross-device Handoff.
/// - `.floating` (iOS / iPadOS): floating rounded card (`20pt`) with full-height flush-left square artwork
///   inheriting the left corners and a crisp straight vertical right edge.
/// - `.docked` (macOS Catalyst): dedicated non-overlapping bottom dock below the workspace with a `1px`
///   top hairline, flush-left full-height square artwork, tabular time display, and speed control.
public struct MiniPlayerBar: View {
    public enum PresentationStyle {
        case floating
        case docked
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Bindable var audioManager = AudioManager.shared
    @Bindable var playbackSync = PlaybackSyncManager.shared
    @Binding var showFullPlayer: Bool
    public let style: PresentationStyle

    private var barHeight: CGFloat {
        style == .docked ? 68 : 64
    }

    public init(showFullPlayer: Binding<Bool>, style: PresentationStyle = .floating) {
        self._showFullPlayer = showFullPlayer
        self.style = style
    }

    public var body: some View {
        VStack(spacing: style == .docked ? 0 : 8) {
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

    // MARK: - Container Styling (Floating vs Dedicated Desktop Dock)

    @ViewBuilder
    private func styledBarContainer<Content: View>(id: String, @ViewBuilder content: () -> Content) -> some View {
        switch style {
        case .floating:
            content()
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
                .accessibilityIdentifier(id)

        case .docked:
            VStack(spacing: 0) {
                Rectangle()
                    .fill(HelvetTheme.hairline)
                    .frame(height: HelvetTheme.hairlineWidth)

                content()
                    .frame(height: barHeight)
                    .frame(maxWidth: .infinity)
                    .background(HelvetTheme.rail)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(id)
        }
    }

    // MARK: - Local Active / Paused Mini-Player Bar

    private func localMiniPlayerBar(_ episode: PlayableEpisode) -> some View {
        styledBarContainer(id: "helvet.miniplayer.bar") {
            HStack(spacing: 0) {
                // Full-height, flush-left square artwork with crisp straight vertical right edge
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

                    HStack(spacing: style == .docked ? 12 : 8) {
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

                        if style == .docked {
                            // Desktop tabular timestamp + quick speed pill
                            if audioManager.duration > 0 {
                                HStack(spacing: 4) {
                                    Text(formatTime(seconds: Int(audioManager.currentTime)))
                                        .foregroundStyle(HelvetTheme.inkSecondary)
                                    Text("/")
                                        .foregroundStyle(HelvetTheme.inkTertiary)
                                    Text(formatTime(seconds: Int(audioManager.duration)))
                                        .foregroundStyle(HelvetTheme.inkTertiary)
                                }
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                            }

                            Button {
                                audioManager.cyclePlaybackRate()
                            } label: {
                                Text(String(format: "%.1fx", audioManager.playbackRate))
                                    .font(.system(.caption, design: .rounded, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(abs(audioManager.playbackRate - 1.0) > 0.05 ? HelvetTheme.accent : HelvetTheme.inkSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(HelvetTheme.surface, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Playback speed \(String(format: "%.1fx", audioManager.playbackRate))")
                        }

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
                                    .frame(width: style == .docked ? 40 : 38, height: style == .docked ? 40 : 38)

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
                    .padding(.leading, style == .docked ? 16 : 12)
                    .padding(.trailing, style == .docked ? 18 : 10)
                    .frame(maxHeight: .infinity)
                }
            }
        }
    }

    // MARK: - Cross-Device Remote Playback Handoff Bar

    private func remoteHandoffBar(_ remote: RemotePlaybackSession) -> some View {
        TimelineView(.periodic(from: .now, by: remote.isPlaying ? 1.0 : 60.0)) { context in
            let livePos = remote.estimatedPosition(at: context.date)
            let progress: Double = {
                guard let dur = remote.durationSecs, dur > 0 else { return 0 }
                return max(0, min(1, livePos / Double(dur)))
            }()

            styledBarContainer(id: "helvet.handoff.bar") {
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

                        HStack(spacing: 12) {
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
                                .padding(.horizontal, 14)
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
                        .padding(.leading, style == .docked ? 16 : 12)
                        .padding(.trailing, style == .docked ? 18 : 10)
                        .frame(maxHeight: .infinity)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func compactRemoteBanner(_ remote: RemotePlaybackSession) -> some View {
        let bannerRow = HStack(spacing: 8) {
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

        switch style {
        case .floating:
            bannerRow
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

        case .docked:
            VStack(spacing: 0) {
                Rectangle()
                    .fill(HelvetTheme.hairline)
                    .frame(height: HelvetTheme.hairlineWidth)
                bannerRow
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(HelvetTheme.surface)
            }
        }
    }
}
