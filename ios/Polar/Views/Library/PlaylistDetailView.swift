import SwiftUI
import SwiftData

public struct PlaylistDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var playlist: PlaylistItem
    @Bindable var audioManager = AudioManager.shared
    @Bindable var playlistManager = PlaylistManager.shared

    @Query(sort: \PlaylistEpisodeItem.position, order: .forward)
    private var allPlaylistEpisodes: [PlaylistEpisodeItem]
    @Query private var allPodcasts: [PodcastItem]

    @State private var isEditingOrder: Bool = false
    @State private var shareTarget: ShareTarget? = nil

    public init(playlist: PlaylistItem) {
        self.playlist = playlist
    }

    private var episodesInPlaylist: [PlaylistEpisodeItem] {
        allPlaylistEpisodes.filter { $0.playlistId == playlist.id }
    }

    public var body: some View {
        ZStack {
            BrandTheme.bgPrimary.ignoresSafeArea()

            VStack(spacing: 0) {
                // Borderless Warm-Stone Playlist Header Tile (20pt radius)
                VStack(spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(playlist.title)
                                    .font(.system(.title2, design: .rounded, weight: .bold))
                                    .foregroundStyle(HelvetTheme.inkPrimary)

                                if playlist.isSmart {
                                    HelvetStatusPill("Smart", kind: .info, onSurfaceBackground: true)
                                }

                                if playlistManager.activePlaylistId == playlist.id {
                                    HelvetStatusPill("Active", kind: .positive, onSurfaceBackground: true)
                                }
                            }

                            if let desc = playlist.playlistDescription, !desc.isEmpty {
                                Text(desc)
                                    .font(.subheadline)
                                    .foregroundStyle(HelvetTheme.inkSecondary)
                                    .lineLimit(2)
                            }

                            Text("\(episodesInPlaylist.count) \(episodesInPlaylist.count == 1 ? "episode" : "episodes")")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(HelvetTheme.inkTertiary)

                            if let lastGuid = playlist.lastPlayedEpisodeGuid,
                               let lastEp = episodesInPlaylist.first(where: { $0.episodeGuid == lastGuid }) {
                                let pos = Int(playlist.lastPlayedPositionSecs ?? 0)
                                Text("Resume: \(lastEp.episodeTitle) (\(formatSeconds(pos)))")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.accent)
                                    .lineLimit(1)
                                    .padding(.top, 2)
                            }
                        }

                        Spacer()

                        Button {
                            playPlaylist()
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(HelvetTheme.accentFill)
                                    .frame(width: 52, height: 52)
                                Image(systemName: isPlaylistPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(HelvetTheme.accentOnFill)
                                    .offset(x: isPlaylistPlaying ? 0 : 1.5)
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    // Playlist Settings Toggle
                    Toggle(isOn: $playlist.autoRemoveFinished) {
                        Text("Auto-remove completed episodes")
                            .font(.system(.subheadline, design: .rounded, weight: .medium))
                            .foregroundStyle(HelvetTheme.inkSecondary)
                    }
                    .tint(HelvetTheme.accent)
                    .onChange(of: playlist.autoRemoveFinished) { _, newValue in
                        Task {
                            _ = try? await APIClient.shared.createPlaylist(
                                title: playlist.title,
                                autoRemoveFinished: newValue,
                                uuid: playlist.id
                            )
                        }
                    }
                }
                .padding(20)
                .polarCard(cornerRadius: HelvetTheme.radiusCard)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

                // Episode List
                if episodesInPlaylist.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "plus.rectangle.on.folder")
                            .font(.system(size: 40))
                            .foregroundStyle(BrandTheme.textMuted)
                        Text("Playlist is empty")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                        Text("Add episodes using the 'Add to Playlist' action across Polar.")
                            .font(.system(size: 13))
                            .foregroundStyle(BrandTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(episodesInPlaylist) { ep in
                            HStack(spacing: 12) {
                                AsyncArtworkView(urlString: ep.podcastArtworkUrl, size: 46, isCircular: true)

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(ep.episodeTitle)
                                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                            .foregroundStyle(HelvetTheme.inkPrimary)
                                            .lineLimit(1)

                                        if ep.isCompleted {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(HelvetTheme.positive)
                                        }
                                    }

                                    HStack(spacing: 6) {
                                        Text(ep.podcastTitle)
                                            .font(.caption)
                                            .foregroundStyle(HelvetTheme.inkSecondary)
                                            .lineLimit(1)

                                        if let dur = ep.durationSecs, dur > 0 {
                                            Text("·")
                                                .foregroundStyle(HelvetTheme.inkTertiary)
                                            Text(formatSeconds(dur))
                                                .font(.caption)
                                                .monospacedDigit()
                                                .foregroundStyle(HelvetTheme.inkTertiary)
                                        }
                                    }
                                }

                                Spacer()

                                Button {
                                    playSingleEpisode(ep)
                                } label: {
                                    Image(systemName: isCurrentEpisode(ep) ? "waveform" : "play.fill")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(isCurrentEpisode(ep) ? HelvetTheme.accentOnFill : HelvetTheme.inkPrimary)
                                        .frame(width: 36, height: 36)
                                        .background(isCurrentEpisode(ep) ? HelvetTheme.accentFill : HelvetTheme.surface, in: Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 6)
                            .listRowBackground(HelvetTheme.canvas)
                            .listRowSeparatorTint(HelvetTheme.hairline)
                            .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
                            .contextMenu {
                                if let podId = ep.podcastId, podId > 0 {
                                    let matchedPod = allPodcasts.first(where: { $0.id == podId })
                                    let target = matchedPod.map { PodcastTarget(podcast: $0) } ?? PodcastTarget(
                                        podcastId: podId,
                                        title: ep.podcastTitle,
                                        artworkUrl: ep.podcastArtworkUrl,
                                        isSubscribedHint: false
                                    )
                                    NavigationLink(destination: PodcastDetailView(target: target)) {
                                        Label("View Podcast (\(ep.podcastTitle))", systemImage: "radio")
                                    }
                                }

                                Button {
                                    if let enc = ep.enclosureUrl, !enc.isEmpty {
                                        let matchedPod = allPodcasts.first(where: { $0.id == (ep.podcastId ?? -1) })
                                        let playable = PlayableEpisode(
                                            podcastId: ep.podcastId ?? 0,
                                            podcastTitle: ep.podcastTitle,
                                            podcastArtworkUrl: ep.podcastArtworkUrl,
                                            episodeGuid: ep.episodeGuid,
                                            episodeTitle: ep.episodeTitle,
                                            enclosureUrl: enc,
                                            durationSecs: ep.durationSecs,
                                            feedUrl: matchedPod?.feedUrl
                                        )
                                        QueueManager.shared.addToQueue(episode: playable, playNext: true, modelContext: modelContext)
                                    }
                                } label: {
                                    Label("Play Next", systemImage: "text.insert")
                                }

                                Button {
                                    let matchedPod = allPodcasts.first(where: { $0.id == (ep.podcastId ?? -1) })
                                    shareTarget = ShareTarget(
                                        podcastId: ep.podcastId,
                                        feedUrl: matchedPod?.feedUrl,
                                        podcastTitle: ep.podcastTitle,
                                        artworkUrl: ep.podcastArtworkUrl,
                                        episodeGuid: ep.episodeGuid,
                                        episodeTitle: ep.episodeTitle
                                    )
                                } label: {
                                    Label("Share Episode", systemImage: "square.and.arrow.up")
                                }
                            }
                        }
                        .onDelete(perform: removeEpisodes)
                        .onMove(perform: moveEpisodes)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
        }
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if !episodesInPlaylist.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
            }
        }
        .sheet(item: $shareTarget) { target in
            ShareLinksSheet(target: target)
        }
    }

    private var isPlaylistPlaying: Bool {
        playlistManager.activePlaylistId == playlist.id && audioManager.isPlaying
    }

    private func isCurrentEpisode(_ ep: PlaylistEpisodeItem) -> Bool {
        audioManager.currentEpisode?.episodeGuid == ep.episodeGuid
    }

    private func playPlaylist() {
        playlistManager.setActivePlaylist(playlist)
        if let lastGuid = playlist.lastPlayedEpisodeGuid,
           let lastEp = episodesInPlaylist.first(where: { $0.episodeGuid == lastGuid }) {
            playSingleEpisode(lastEp, startAt: playlist.lastPlayedPositionSecs ?? 0)
        } else if let first = episodesInPlaylist.first {
            playSingleEpisode(first, startAt: 0)
        }
    }

    private func playSingleEpisode(_ ep: PlaylistEpisodeItem, startAt: Double = -1) {
        playlistManager.setActivePlaylist(playlist)
        guard let enc = ep.enclosureUrl, !enc.isEmpty else { return }
        let matchedPod = ep.podcastId.flatMap { pid in allPodcasts.first(where: { $0.id == pid }) }
        let playable = PlayableEpisode(
            podcastId: ep.podcastId ?? 0,
            podcastTitle: ep.podcastTitle,
            podcastArtworkUrl: ep.podcastArtworkUrl,
            episodeGuid: ep.episodeGuid,
            episodeTitle: ep.episodeTitle,
            enclosureUrl: enc,
            durationSecs: ep.durationSecs,
            feedUrl: matchedPod?.feedUrl
        )
        audioManager.play(episode: playable, startAt: startAt, source: .playlist(id: playlist.id))
    }

    private func removeEpisodes(at offsets: IndexSet) {
        for idx in offsets {
            let ep = episodesInPlaylist[idx]
            playlistManager.removeEpisode(guid: ep.episodeGuid, from: playlist, modelContext: modelContext)
        }
    }

    private func moveEpisodes(from source: IndexSet, to destination: Int) {
        var updatedGuids = playlist.episodeGuids
        updatedGuids.move(fromOffsets: source, toOffset: destination)
        playlistManager.reorderEpisodes(playlist: playlist, newGuids: updatedGuids, modelContext: modelContext)
    }

    private func formatSeconds(_ s: Int) -> String {
        let m = s / 60
        return String(format: "%d:%02d", m, s % 60)
    }
}
