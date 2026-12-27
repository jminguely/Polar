import Foundation
import SwiftData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@Observable
public final class QueueManager {
    public static let shared = QueueManager()

    private init() {}

    // MARK: - Helpers

    @MainActor
    public func isQueued(episodeGuid: String, modelContext: ModelContext) -> Bool {
        let target = episodeGuid
        var desc = FetchDescriptor<QueueEpisodeItem>(predicate: #Predicate { $0.episodeGuid == target })
        desc.fetchLimit = 1
        return ((try? modelContext.fetch(desc))?.isEmpty == false)
    }

    @MainActor
    public func fetchOrderedQueue(modelContext: ModelContext) -> [QueueEpisodeItem] {
        let desc = FetchDescriptor<QueueEpisodeItem>(sortBy: [SortDescriptor(\.position, order: .forward)])
        return (try? modelContext.fetch(desc)) ?? []
    }

    /// Ensures a local CloudKit-synced `PodcastItem` exists for a feed URL (even if unsubscribed)
    /// using deterministic FNV-1a IDs so all Apple devices converge on the exact same `podcastId`.
    @MainActor
    public func ensurePodcastId(
        podcastId: Int,
        feedUrl: String?,
        title: String,
        artworkUrl: String?,
        modelContext: ModelContext
    ) async -> Int {
        if podcastId > 0 {
            return podcastId
        }
        guard let feed = feedUrl, !feed.isEmpty else {
            return 0
        }
        let normTarget = PodcastItem.normalizeFeedUrl(feed)
        if let localPods = try? modelContext.fetch(FetchDescriptor<PodcastItem>()),
           let match = localPods.first(where: { PodcastItem.normalizeFeedUrl($0.feedUrl) == normTarget }),
           match.id > 0 {
            return match.id
        }

        let newId = PodcastItem.stableId(forFeedUrl: feed)
        let newPod = PodcastItem(
            id: newId,
            title: title.isEmpty ? "Podcast" : title,
            feedUrl: feed,
            artworkUrl: artworkUrl,
            isSubscribed: false,
            syncOrder: "newest_first"
        )
        modelContext.insert(newPod)
        try? modelContext.save()
        return newId
    }

    // MARK: - Enqueue (Play Next & Add to End)

    @MainActor
    public func addToQueue(
        episode: PlayableEpisode,
        playNext: Bool = false,
        modelContext: ModelContext
    ) {
        var ordered = fetchOrderedQueue(modelContext: modelContext)
        let savedProgress = Int(AudioManager.shared.getSavedProgress(for: episode.episodeGuid) ?? 0)

        let currentGuid = AudioManager.shared.currentEpisode?.episodeGuid
        let insertAfterGuid: String? = (playNext && currentGuid != nil && ordered.contains(where: { $0.episodeGuid == currentGuid })) ? currentGuid : nil

        let targetIndex: Int
        if playNext {
            if let after = insertAfterGuid, let idx = ordered.firstIndex(where: { $0.episodeGuid == after }) {
                targetIndex = min(idx + 1, ordered.count)
            } else {
                targetIndex = 0
            }
        } else {
            targetIndex = ordered.count
        }

        var resolvedPodId = episode.podcastId
        if resolvedPodId <= 0, let feed = episode.feedUrl, !feed.isEmpty {
            resolvedPodId = PodcastItem.stableId(forFeedUrl: feed)
        }

        if let existingIdx = ordered.firstIndex(where: { $0.episodeGuid == episode.episodeGuid }) {
            let existing = ordered[existingIdx]
            if playNext {
                ordered.remove(at: existingIdx)
                let adjustedIdx: Int
                if let after = insertAfterGuid, let afterIdx = ordered.firstIndex(where: { $0.episodeGuid == after }) {
                    adjustedIdx = min(afterIdx + 1, ordered.count)
                } else {
                    adjustedIdx = 0
                }
                ordered.insert(existing, at: adjustedIdx)
            }
            existing.progressSecs = max(existing.progressSecs, savedProgress)
            if existing.podcastId <= 0 && resolvedPodId > 0 {
                existing.podcastId = resolvedPodId
            }
        } else {
            let newItem = QueueEpisodeItem(
                podcastId: resolvedPodId,
                podcastTitle: episode.podcastTitle,
                podcastArtworkUrl: episode.podcastArtworkUrl,
                episodeGuid: episode.episodeGuid,
                episodeTitle: episode.episodeTitle,
                enclosureUrl: episode.enclosureUrl,
                durationSecs: episode.durationSecs,
                position: targetIndex,
                progressSecs: savedProgress
            )
            modelContext.insert(newItem)
            ordered.insert(newItem, at: min(targetIndex, ordered.count))
        }

        for (i, item) in ordered.enumerated() {
            item.position = i
        }

        let epGuid = episode.episodeGuid
        let inbDesc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        if let inb = try? modelContext.fetch(inbDesc).first {
            inb.isQueued = true
        }

        try? modelContext.save()

        #if canImport(UIKit)
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
        #endif
    }

    // MARK: - Remove / Reorder / Clear

    @MainActor
    public func remove(episodeGuid: String, modelContext: ModelContext) {
        let target = episodeGuid
        let desc = FetchDescriptor<QueueEpisodeItem>(predicate: #Predicate { $0.episodeGuid == target })
        let matches = (try? modelContext.fetch(desc)) ?? []
        for item in matches {
            modelContext.delete(item)
        }

        let inbDesc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.episodeGuid == target })
        if let inb = try? modelContext.fetch(inbDesc).first {
            inb.isQueued = false
        }

        try? modelContext.save()

        let remaining = fetchOrderedQueue(modelContext: modelContext)
        for (i, item) in remaining.enumerated() {
            item.position = i
        }
        try? modelContext.save()
    }

    @MainActor
    public func reorder(orderedItems: [QueueEpisodeItem], modelContext: ModelContext) {
        for (i, item) in orderedItems.enumerated() {
            item.position = i
        }
        try? modelContext.save()
    }

    @MainActor
    public func moveToTop(episodeGuid: String, modelContext: ModelContext) {
        var items = fetchOrderedQueue(modelContext: modelContext)
        guard let idx = items.firstIndex(where: { $0.episodeGuid == episodeGuid }), idx > 0 else { return }
        let moved = items.remove(at: idx)
        items.insert(moved, at: 0)
        reorder(orderedItems: items, modelContext: modelContext)
    }

    @MainActor
    public func clear(modelContext: ModelContext) {
        let all = fetchOrderedQueue(modelContext: modelContext)
        for it in all {
            modelContext.delete(it)
        }
        if let inboxItems = try? modelContext.fetch(FetchDescriptor<NewEpisodeItem>()) {
            for inb in inboxItems where inb.isQueued {
                inb.isQueued = false
            }
        }
        try? modelContext.save()
    }

    // MARK: - Pruning & Progress Sync

    /// Remove any queued item already finished or skipped in ListeningJournal.
    @MainActor
    public func pruneCompletedEpisodes(modelContext: ModelContext) {
        let journal = (try? modelContext.fetch(FetchDescriptor<JournalEntryItem>())) ?? []
        let finishedGuids = Set(
            journal
                .filter { $0.isSkipped || $0.completionType == "finished" || $0.completionType == "skipped" }
                .map(\.episodeGuid)
        )
        guard !finishedGuids.isEmpty else { return }

        let queued = fetchOrderedQueue(modelContext: modelContext)
        var removedAny = false
        for item in queued {
            if finishedGuids.contains(item.episodeGuid) {
                modelContext.delete(item)
                AudioManager.shared.clearSavedProgress(for: item.episodeGuid)
                removedAny = true
            }
        }

        if removedAny {
            try? modelContext.save()
            let remaining = fetchOrderedQueue(modelContext: modelContext)
            for (i, item) in remaining.enumerated() {
                item.position = i
            }
            try? modelContext.save()
        }
    }

    @MainActor
    public func syncProgressLocally(for episodeGuid: String, progressSecs: Int, modelContext: ModelContext) {
        let target = episodeGuid
        var desc = FetchDescriptor<QueueEpisodeItem>(predicate: #Predicate { $0.episodeGuid == target })
        desc.fetchLimit = 1
        if let item = try? modelContext.fetch(desc).first {
            if item.progressSecs != progressSecs {
                item.progressSecs = max(0, progressSecs)
                try? modelContext.save()
            }
        }
    }

    // MARK: - Playback & Auto-Advance

    @MainActor
    public func playQueuedItem(_ item: QueueEpisodeItem, modelContext: ModelContext) {
        guard let enc = item.enclosureUrl, !enc.isEmpty else { return }
        let targetPodId = item.podcastId
        var podDesc = FetchDescriptor<PodcastItem>(predicate: #Predicate { $0.id == targetPodId })
        podDesc.fetchLimit = 1
        let feedUrl = (try? modelContext.fetch(podDesc).first)?.feedUrl

        if item.progressSecs > 10, AudioManager.shared.getSavedProgressEntry(for: item.episodeGuid) == nil {
            AudioManager.shared.saveSavedProgress(
                for: item.episodeGuid,
                time: Double(item.progressSecs),
                podcastId: item.podcastId,
                durationSecs: item.durationSecs.map(Double.init),
                isSynced: true
            )
        }

        let playable = PlayableEpisode(
            podcastId: item.podcastId,
            podcastTitle: item.podcastTitle,
            podcastArtworkUrl: item.podcastArtworkUrl,
            episodeGuid: item.episodeGuid,
            episodeTitle: item.episodeTitle,
            enclosureUrl: enc,
            durationSecs: item.durationSecs,
            feedUrl: feedUrl
        )
        AudioManager.shared.play(episode: playable, startAt: -1, source: .queue)
    }

    @MainActor
    @discardableResult
    public func advanceToNext(after finishedGuid: String, modelContext: ModelContext) -> Bool {
        pruneCompletedEpisodes(modelContext: modelContext)
        let ordered = fetchOrderedQueue(modelContext: modelContext)
        let remaining = ordered.filter { $0.episodeGuid != finishedGuid }

        guard let nextItem = remaining.first, let enc = nextItem.enclosureUrl, !enc.isEmpty else {
            return false
        }
        playQueuedItem(nextItem, modelContext: modelContext)
        return true
    }
}
