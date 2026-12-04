import Foundation
import SwiftData
import SwiftUI

@Observable
public final class QueueManager {
    public static let shared = QueueManager()

    /// Tracks whether local queue mutations (including clearing to empty) need to be pushed on sync
    public var hasPendingLocalChanges: Bool {
        get { UserDefaults.standard.bool(forKey: kQueueDirtyKey) }
        set { UserDefaults.standard.set(newValue, forKey: kQueueDirtyKey) }
    }

    private let kQueueDirtyKey = "polarr_queue_dirty_v2"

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
        // Check local SwiftData by feed URL first
        let cleanTarget = feed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let localPods = try? modelContext.fetch(FetchDescriptor<PodcastItem>()),
           let match = localPods.first(where: { $0.feedUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == cleanTarget }),
           match.id > 0 {
            return match.id
        }

        // Lazily create/fetch unsubscribed Podcast record on backend
        do {
            let apiPod = try await APIClient.shared.ensurePodcast(
                feedUrl: feed,
                title: title,
                artworkUrl: artworkUrl
            )
            upsertLocalPodcast(apiPod, modelContext: modelContext)
            return apiPod.id
        } catch {
            print("[QueueManager] Failed to lazily ensure podcast: \(error)")
            return 0
        }
    }

    @MainActor
    public func upsertLocalPodcast(_ p: APIPodcast, modelContext: ModelContext) {
        let targetId = p.id
        var desc = FetchDescriptor<PodcastItem>(predicate: #Predicate { $0.id == targetId })
        desc.fetchLimit = 1
        if let existing = try? modelContext.fetch(desc).first {
            existing.title = p.title
            existing.feedUrl = p.feed_url
            existing.artworkUrl = p.artwork_url
            existing.isSubscribed = p.subscribed
            existing.syncOrder = p.sync_order ?? existing.syncOrder
            existing.syncLimit = p.sync_limit ?? existing.syncLimit
            existing.syncStartAfterGuid = p.sync_start_after_guid
            existing.listenedCount = p.listened_count
        } else {
            let item = PodcastItem(
                id: p.id,
                title: p.title,
                feedUrl: p.feed_url,
                artworkUrl: p.artwork_url,
                isSubscribed: p.subscribed,
                syncOrder: p.sync_order ?? "oldest_first",
                syncLimit: p.sync_limit ?? 5,
                syncStartAfterGuid: p.sync_start_after_guid,
                listenedCount: p.listened_count
            )
            modelContext.insert(item)
        }
        try? modelContext.save()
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

        // Determine insertAfterGuid if playing an episode that is currently in the queue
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
        } else {
            let newItem = QueueEpisodeItem(
                id: Int.random(in: 100_000...999_999),
                podcastId: episode.podcastId,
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
        hasPendingLocalChanges = true

        // Mirror isQueued on matching NewEpisodeItem if present
        let epGuid = episode.episodeGuid
        let inbDesc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        if let inb = try? modelContext.fetch(inbDesc).first {
            inb.isQueued = true
        }

        try? modelContext.save()

        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)

        let targetGuid = episode.episodeGuid
        Task { @MainActor in
            let resolvedPodId = await ensurePodcastId(
                podcastId: episode.podcastId,
                feedUrl: episode.feedUrl,
                title: episode.podcastTitle,
                artworkUrl: episode.podcastArtworkUrl,
                modelContext: modelContext
            )
            guard resolvedPodId > 0 else { return }

            do {
                let serverItem = try await APIClient.shared.addToQueue(
                    podcastId: resolvedPodId,
                    episodeGuid: targetGuid,
                    episodeTitle: episode.episodeTitle,
                    enclosureUrl: episode.enclosureUrl,
                    durationSecs: episode.durationSecs,
                    playNext: playNext,
                    insertAfterGuid: insertAfterGuid,
                    progressSecs: savedProgress
                )

                // Re-fetch cleanly after await to avoid detached SwiftData faults or @Attribute(.unique) ID collisions
                let serverId = serverItem.id
                let guidMatches = (try? modelContext.fetch(FetchDescriptor<QueueEpisodeItem>(predicate: #Predicate { $0.episodeGuid == targetGuid }))) ?? []
                let idMatch = (try? modelContext.fetch(FetchDescriptor<QueueEpisodeItem>(predicate: #Predicate { $0.id == serverId })))?.first

                if let existingById = idMatch {
                    // Delete any duplicate temp-ID rows for the same guid
                    for dup in guidMatches where dup.id != serverId {
                        modelContext.delete(dup)
                    }
                    existingById.podcastId = resolvedPodId
                    existingById.progressSecs = max(existingById.progressSecs, serverItem.progress_secs)
                } else if let localMatch = guidMatches.first {
                    localMatch.id = serverId
                    localMatch.podcastId = resolvedPodId
                    localMatch.progressSecs = max(localMatch.progressSecs, serverItem.progress_secs)
                }
                try? modelContext.save()
                hasPendingLocalChanges = false
            } catch {
                print("[QueueManager] Failed remote addToQueue: \(error)")
            }
        }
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
        hasPendingLocalChanges = true
        try? modelContext.save()

        Task {
            do {
                try await APIClient.shared.deleteQueueItemByGuid(episodeGuid: target)
                await MainActor.run {
                    self.hasPendingLocalChanges = false
                }
            } catch {
                print("[QueueManager] Failed remote deleteQueueItemByGuid: \(error)")
            }
        }
    }

    @MainActor
    public func reorder(orderedItems: [QueueEpisodeItem], modelContext: ModelContext) {
        for (i, item) in orderedItems.enumerated() {
            item.position = i
        }
        hasPendingLocalChanges = true
        try? modelContext.save()

        let guids = orderedItems.map(\.episodeGuid)
        Task {
            do {
                try await APIClient.shared.reorderQueueByGuids(episodeGuids: guids)
                await MainActor.run {
                    self.hasPendingLocalChanges = false
                }
            } catch {
                print("[QueueManager] Failed remote reorderQueueByGuids: \(error)")
            }
        }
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
        hasPendingLocalChanges = true
        try? modelContext.save()

        Task {
            do {
                try await APIClient.shared.clearQueue()
                await MainActor.run {
                    self.hasPendingLocalChanges = false
                }
            } catch {
                print("[QueueManager] Failed remote clearQueue: \(error)")
            }
        }
    }

    // MARK: - Pruning & Progress Sync

    /// Remove any queued item already finished or skipped in ListeningJournal (even if played outside the queue)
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

        // Ensure AudioManager knows about item.progressSecs if local store doesn't have a newer timestamp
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
        // Pass startAt: -1 so AudioManager resumes at the unified saved progress!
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
