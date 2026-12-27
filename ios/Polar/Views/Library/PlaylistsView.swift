import SwiftUI
import SwiftData

public struct PlaylistsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PlaylistItem.updatedAt, order: .reverse) private var playlists: [PlaylistItem]
    @Query(sort: \PlaylistEpisodeItem.position, order: .forward) private var allEpisodes: [PlaylistEpisodeItem]

    @Bindable var playlistManager = PlaylistManager.shared
    @Bindable var audioManager = AudioManager.shared

    @State private var showNewPlaylistAlert: Bool = false
    @State private var newPlaylistTitle: String = ""

    public init() {}

    public var body: some View {
        ZStack {
            HelvetTheme.canvas.ignoresSafeArea()

            PlaylistsContentView(
                playlists: playlists,
                allEpisodes: allEpisodes,
                showNewPlaylistAlert: $showNewPlaylistAlert,
                newPlaylistTitle: $newPlaylistTitle
            )
        }
        .refreshable {
            await playlistManager.syncPlaylists(modelContext: modelContext)
        }
        .navigationTitle("Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newPlaylistTitle = ""
                    showNewPlaylistAlert = true
                } label: {
                    Image(systemName: "plus")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(HelvetTheme.inkPrimary)
                }
            }
        }
        .alert("New Playlist", isPresented: $showNewPlaylistAlert) {
            TextField("Playlist title", text: $newPlaylistTitle)
            Button("Create") {
                createPlaylist()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func createPlaylist() {
        let title = newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let playlist = PlaylistItem(title: title)
        modelContext.insert(playlist)
        try? modelContext.save()

        Task {
            _ = try? await APIClient.shared.createPlaylist(
                title: title,
                uuid: playlist.id
            )
        }
    }
}

public struct PlaylistsContentView: View {
    @Environment(\.modelContext) private var modelContext
    public let playlists: [PlaylistItem]
    public let allEpisodes: [PlaylistEpisodeItem]

    @Binding public var showNewPlaylistAlert: Bool
    @Binding public var newPlaylistTitle: String

    @Bindable var playlistManager = PlaylistManager.shared
    @Bindable var audioManager = AudioManager.shared

    public init(
        playlists: [PlaylistItem],
        allEpisodes: [PlaylistEpisodeItem],
        showNewPlaylistAlert: Binding<Bool>,
        newPlaylistTitle: Binding<String>
    ) {
        self.playlists = playlists
        self.allEpisodes = allEpisodes
        self._showNewPlaylistAlert = showNewPlaylistAlert
        self._newPlaylistTitle = newPlaylistTitle
    }

    public var body: some View {
        VStack(spacing: 0) {
            if playlists.isEmpty {
                Spacer()
                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(HelvetTheme.surface)
                            .frame(width: 76, height: 76)
                        Image(systemName: "music.note.list")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkTertiary)
                    }

                    Text("No Playlists Yet")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(HelvetTheme.inkPrimary)

                    Text("Create custom playlists to group episodes across any of your podcasts.")
                        .font(.subheadline)
                        .foregroundStyle(HelvetTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)

                    Button {
                        newPlaylistTitle = ""
                        showNewPlaylistAlert = true
                    } label: {
                        Label("Create Playlist", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.polarPrimary)
                    .padding(.top, 4)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(playlists.enumerated()), id: \.element.id) { index, playlist in
                            let playlistEps = allEpisodes.filter { $0.playlistId == playlist.id }
                            let isPlayingThis = playlistManager.activePlaylistId == playlist.id && audioManager.isPlaying

                            HStack(spacing: 14) {
                                NavigationLink(destination: PlaylistDetailView(playlist: playlist)) {
                                    HStack(spacing: 14) {
                                        if let firstArt = playlistEps.first?.podcastArtworkUrl {
                                            AsyncArtworkView(urlString: firstArt, size: 52, cornerRadius: 12)
                                        } else {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .fill(HelvetTheme.surface)
                                                    .frame(width: 52, height: 52)
                                                Image(systemName: "music.note.list")
                                                    .font(.system(size: 20, weight: .semibold))
                                                    .foregroundStyle(HelvetTheme.inkTertiary)
                                            }
                                        }

                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(playlist.title)
                                                    .font(.system(.body, design: .rounded, weight: .semibold))
                                                    .foregroundStyle(HelvetTheme.inkPrimary)
                                                    .lineLimit(1)

                                                if playlist.isSmart {
                                                    HelvetStatusPill("Smart", kind: .info)
                                                }

                                                if playlistManager.activePlaylistId == playlist.id {
                                                    HelvetStatusPill("Active", kind: .positive)
                                                }
                                            }

                                            Text("\(playlistEps.count) \(playlistEps.count == 1 ? "episode" : "episodes")")
                                                .font(.caption)
                                                .monospacedDigit()
                                                .foregroundStyle(HelvetTheme.inkSecondary)

                                            if let lastGuid = playlist.lastPlayedEpisodeGuid,
                                               let lastEp = playlistEps.first(where: { $0.episodeGuid == lastGuid }) {
                                                let pos = Int(playlist.lastPlayedPositionSecs ?? 0)
                                                Text("Resume: \(lastEp.episodeTitle) (\(pos / 60):\(String(format: "%02d", pos % 60)))")
                                                    .font(.caption2.weight(.semibold))
                                                    .monospacedDigit()
                                                    .foregroundStyle(HelvetTheme.accent)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("helvet.playlists.row.\(index)")

                                Button {
                                    togglePlayPlaylist(playlist, episodes: playlistEps)
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(isPlayingThis ? HelvetTheme.accentFill : HelvetTheme.surface)
                                            .frame(width: 40, height: 40)
                                        Image(systemName: isPlayingThis ? "pause.fill" : "play.fill")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(isPlayingThis ? HelvetTheme.accentOnFill : HelvetTheme.inkPrimary)
                                            .offset(x: isPlayingThis ? 0 : 1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .contextMenu {
                                Button(role: .destructive) {
                                    deletePlaylist(playlist)
                                } label: {
                                    Label("Delete Playlist", systemImage: "trash.fill")
                                }
                            }

                            if index < playlists.count - 1 {
                                Rectangle()
                                    .fill(HelvetTheme.hairline)
                                    .frame(height: HelvetTheme.hairlineWidth)
                                    .padding(.leading, 86)
                                    .padding(.trailing, 20)
                            }
                        }
                    }
                    .padding(.bottom, 108)
                }
            }
        }
    }

    private func togglePlayPlaylist(_ playlist: PlaylistItem, episodes: [PlaylistEpisodeItem]) {
        if playlistManager.activePlaylistId == playlist.id && audioManager.isPlaying {
            audioManager.pause()
            return
        }

        playlistManager.setActivePlaylist(playlist)
        if let lastGuid = playlist.lastPlayedEpisodeGuid,
           let lastEp = episodes.first(where: { $0.episodeGuid == lastGuid }) {
            playSingle(lastEp, startAt: playlist.lastPlayedPositionSecs ?? 0)
        } else if let first = episodes.first {
            playSingle(first, startAt: 0)
        }
    }

    private func playSingle(_ ep: PlaylistEpisodeItem, startAt: Double) {
        guard let enc = ep.enclosureUrl, !enc.isEmpty else { return }
        let playable = PlayableEpisode(
            podcastId: ep.podcastId ?? 0,
            podcastTitle: ep.podcastTitle,
            podcastArtworkUrl: ep.podcastArtworkUrl,
            episodeGuid: ep.episodeGuid,
            episodeTitle: ep.episodeTitle,
            enclosureUrl: enc,
            durationSecs: ep.durationSecs
        )
        audioManager.play(episode: playable, startAt: startAt)
    }

    private func deletePlaylist(_ item: PlaylistItem) {
        if playlistManager.activePlaylistId == item.id {
            playlistManager.setActivePlaylist(nil)
        }
        let uId = item.id
        modelContext.delete(item)
        Task {
            try? await APIClient.shared.deletePlaylist(uuid: uId)
        }
        try? modelContext.save()
    }
}
