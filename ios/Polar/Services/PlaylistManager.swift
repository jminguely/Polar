import Foundation
import SwiftData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@Observable
public final class PlaylistManager {
    public static let shared = PlaylistManager()

    public private(set) var activePlaylistId: String?
    public private(set) var activePlaylistTitle: String?

    private init() {
        activePlaylistId = UserDefaults.standard.string(forKey: "polar_active_playlist_id")
        activePlaylistTitle = UserDefaults.standard.string(forKey: "polar_active_playlist_title")
    }

    public func setActivePlaylist(_ playlist: PlaylistItem?) {
        activePlaylistId = playlist?.id
        activePlaylistTitle = playlist?.title
        if let pl = playlist {
            UserDefaults.standard.set(pl.id, forKey: "polar_active_playlist_id")
            UserDefaults.standard.set(pl.title, forKey: "polar_active_playlist_title")
        } else {
            UserDefaults.standard.removeObject(forKey: "polar_active_playlist_id")
            UserDefaults.standard.removeObject(forKey: "polar_active_playlist_title")
        }
    }

    @MainActor
    public func recordPlaybackProgress(
        episodeGuid: String,
        positionSecs: Double,
        modelContext: ModelContext
    ) {
        guard let pId = activePlaylistId else { return }
        var desc = FetchDescriptor<PlaylistItem>(predicate: #Predicate { $0.id == pId })
        desc.fetchLimit = 1
        if let playlist = try? modelContext.fetch(desc).first {
            playlist.lastPlayedEpisodeGuid = episodeGuid
            playlist.lastPlayedPositionSecs = positionSecs
            playlist.updatedAt = Date()
            try? modelContext.save()
        }
    }

    @MainActor
    public func addEpisode(
        guid: String,
        title: String,
        podcastId: Int?,
        podcastTitle: String,
        podcastArtworkUrl: String?,
        enclosureUrl: String?,
        durationSecs: Int?,
        to playlist: PlaylistItem,
        modelContext: ModelContext
    ) {
        let epId = "\(playlist.id)_\(guid)"
        var desc = FetchDescriptor<PlaylistEpisodeItem>(predicate: #Predicate { $0.id == epId })
        desc.fetchLimit = 1

        if (try? modelContext.fetch(desc).first) == nil {
            let pos = playlist.episodeGuids.count
            let newEpisode = PlaylistEpisodeItem(
                id: epId,
                playlistId: playlist.id,
                episodeGuid: guid,
                episodeTitle: title,
                podcastId: podcastId,
                podcastTitle: podcastTitle,
                podcastArtworkUrl: podcastArtworkUrl,
                enclosureUrl: enclosureUrl,
                durationSecs: durationSecs,
                position: pos,
                isCompleted: false,
                addedAt: Date()
            )
            modelContext.insert(newEpisode)
            playlist.episodeGuids.append(guid)
            playlist.updatedAt = Date()
            try? modelContext.save()

            #if canImport(UIKit)
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
            #endif
        }
    }

    @MainActor
    public func removeEpisode(guid: String, from playlist: PlaylistItem, modelContext: ModelContext) {
        playlist.episodeGuids.removeAll(where: { $0 == guid })
        if playlist.lastPlayedEpisodeGuid == guid {
            playlist.lastPlayedEpisodeGuid = playlist.episodeGuids.first
            playlist.lastPlayedPositionSecs = 0
        }
        playlist.updatedAt = Date()

        let epId = "\(playlist.id)_\(guid)"
        var desc = FetchDescriptor<PlaylistEpisodeItem>(predicate: #Predicate { $0.id == epId })
        desc.fetchLimit = 1
        if let existing = try? modelContext.fetch(desc).first {
            modelContext.delete(existing)
        }
        try? modelContext.save()
    }

    @MainActor
    public func reorderEpisodes(playlist: PlaylistItem, newGuids: [String], modelContext: ModelContext) {
        playlist.episodeGuids = newGuids
        playlist.updatedAt = Date()

        let pId = playlist.id
        let desc = FetchDescriptor<PlaylistEpisodeItem>(predicate: #Predicate { $0.playlistId == pId })
        if let episodes = try? modelContext.fetch(desc) {
            for ep in episodes {
                if let newPos = newGuids.firstIndex(of: ep.episodeGuid) {
                    ep.position = newPos
                }
            }
        }
        try? modelContext.save()
    }

    /// Called by AudioManager when an episode finishes playback.
    /// Handles continuous auto-advancing to the next episode in the active playlist.
    @MainActor
    public func handleEpisodeFinished(episodeGuid: String, modelContext: ModelContext) {
        guard let pId = activePlaylistId else { return }

        var plDesc = FetchDescriptor<PlaylistItem>(predicate: #Predicate { $0.id == pId })
        plDesc.fetchLimit = 1
        guard let playlist = try? modelContext.fetch(plDesc).first else { return }

        let epId = "\(pId)_\(episodeGuid)"
        var epDesc = FetchDescriptor<PlaylistEpisodeItem>(predicate: #Predicate { $0.id == epId })
        epDesc.fetchLimit = 1
        let currentEpItem = try? modelContext.fetch(epDesc).first

        if playlist.autoRemoveFinished {
            playlist.episodeGuids.removeAll(where: { $0 == episodeGuid })
            if let item = currentEpItem {
                modelContext.delete(item)
            }
        } else {
            currentEpItem?.isCompleted = true
        }

        let allDesc = FetchDescriptor<PlaylistEpisodeItem>(
            predicate: #Predicate { $0.playlistId == pId },
            sortBy: [SortDescriptor(\.position, order: .forward)]
        )
        let allEpisodes = (try? modelContext.fetch(allDesc)) ?? []
        let remaining = allEpisodes.filter { $0.episodeGuid != episodeGuid && !$0.isCompleted }

        if let nextEp = remaining.first, let enclosure = nextEp.enclosureUrl, !enclosure.isEmpty {
            playlist.lastPlayedEpisodeGuid = nextEp.episodeGuid
            playlist.lastPlayedPositionSecs = 0.0
            playlist.updatedAt = Date()
            try? modelContext.save()

            let playable = PlayableEpisode(
                podcastId: nextEp.podcastId ?? 0,
                podcastTitle: nextEp.podcastTitle,
                podcastArtworkUrl: nextEp.podcastArtworkUrl,
                episodeGuid: nextEp.episodeGuid,
                episodeTitle: nextEp.episodeTitle,
                enclosureUrl: enclosure,
                durationSecs: nextEp.durationSecs
            )

            Task { @MainActor in
                AudioManager.shared.play(episode: playable, startAt: -1, source: .playlist(id: pId))
            }
        } else {
            playlist.lastPlayedEpisodeGuid = nil
            playlist.lastPlayedPositionSecs = 0.0
            playlist.updatedAt = Date()
            try? modelContext.save()
        }
    }
}
