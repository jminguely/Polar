import Foundation
import SwiftData
import SwiftUI

@Observable
public final class SyncManager {
    public static let shared = SyncManager()

    public var isSyncing: Bool = false
    public var lastSyncTime: Date?
    public var syncError: String?

    private let kLastSyncTokenKey = "polarr_last_sync_token"

    private init() {}

    public static func parseServerDate(_ str: String?) -> Date? {
        guard let str = str?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty else { return nil }

        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: str) { return d }

        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        if let d = f2.date(from: str) { return d }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        for format in [
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSSZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSS",
            "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd HH:mm:ss.SSSSSS",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd"
        ] {
            df.dateFormat = format
            if let d = df.date(from: str) { return d }
        }
        return nil
    }

    @MainActor
    public func sync(modelContext: ModelContext, force: Bool = false) async {
        guard !isSyncing else { return }

        if !force, let last = lastSyncTime, Date().timeIntervalSince(last) < 20 {
            return
        }

        isSyncing = true
        syncError = nil
        defer { isSyncing = false }

        do {
            // 1. Gather unsynced local journal entries, dirty episode progress, and queue mutations
            let descriptor = FetchDescriptor<JournalEntryItem>(predicate: #Predicate { !$0.isSynced })
            let unsyncedEntries = (try modelContext.fetch(descriptor)).filter { $0.podcastId > 0 }

            let unsyncedProgress = AudioManager.shared.unsyncedProgressEntries()
            let progressPayloads: [[String: Any]]? = unsyncedProgress.isEmpty ? nil : unsyncedProgress.map { pr in
                var dict: [String: Any] = [
                    "podcast_id": pr.podcastId,
                    "episode_guid": pr.episodeGuid,
                    "progress_secs": Int(pr.progressSecs),
                    "updated_at": ISO8601DateFormatter().string(from: pr.updatedAt)
                ]
                if let dur = pr.durationSecs {
                    dict["duration_secs"] = Int(dur)
                }
                return dict
            }

            // Only push queue snapshot when local queue has pending changes (including intentional clear to empty [])
            let shouldPushQueue = QueueManager.shared.hasPendingLocalChanges
            var queuePayloads: [[String: Any]]? = nil
            if shouldPushQueue {
                let localQueue = QueueManager.shared.fetchOrderedQueue(modelContext: modelContext)
                queuePayloads = localQueue.filter { $0.podcastId > 0 }.map { q in
                    let unifiedProg = Int(AudioManager.shared.getSavedProgress(for: q.episodeGuid) ?? Double(q.progressSecs))
                    var dict: [String: Any] = [
                        "podcast_id": q.podcastId,
                        "episode_guid": q.episodeGuid,
                        "episode_title": q.episodeTitle,
                        "position": q.position,
                        "progress_secs": unifiedProg
                    ]
                    if let enc = q.enclosureUrl { dict["enclosure_url"] = enc }
                    if let dur = q.durationSecs { dict["duration_secs"] = dur }
                    return dict
                }
            }

            if !unsyncedEntries.isEmpty || queuePayloads != nil || progressPayloads != nil {
                let payloads = unsyncedEntries.map { entry -> [String: Any] in
                    var dict: [String: Any] = [
                        "podcast_id": entry.podcastId,
                        "episode_guid": entry.episodeGuid,
                        "episode_title": entry.episodeTitle,
                        "completion_type": entry.completionType,
                        "played_at": ISO8601DateFormatter().string(from: entry.playedAt)
                    ]
                    if let dur = entry.episodeDurationSecs { dict["episode_duration_secs"] = dur }
                    if let tl = entry.timeListenedSecs { dict["time_listened_secs"] = tl }
                    if let r = entry.rating { dict["rating"] = r }
                    if let n = entry.personalNote { dict["personal_note"] = n }
                    return dict
                }
                try await APIClient.shared.syncPush(
                    journalPayloads: payloads,
                    queuePayloads: queuePayloads,
                    progressPayloads: progressPayloads
                )
                for entry in unsyncedEntries {
                    entry.isSynced = true
                }
                if !unsyncedProgress.isEmpty {
                    AudioManager.shared.markProgressSynced(for: unsyncedProgress.map(\.episodeGuid))
                }
                if shouldPushQueue {
                    QueueManager.shared.hasPendingLocalChanges = false
                }
                try modelContext.save()
            }

            await Task.yield()

            // 2. Incremental Pull
            let lastToken = force ? nil : UserDefaults.standard.string(forKey: kLastSyncTokenKey)
            let pullResult = try await APIClient.shared.syncPull(since: lastToken)

            await Task.yield()

            // 3. Upsert subscriptions AND referenced unsubscribed podcasts
            let allLocalPods = (try? modelContext.fetch(FetchDescriptor<PodcastItem>())) ?? []
            var podDict: [Int: PodcastItem] = [:]
            for pod in allLocalPods {
                podDict[pod.id] = pod
            }

            let serverSubscribedIds = Set(pullResult.subscriptions.map(\.id))
            // Mark any locally subscribed podcast that is no longer subscribed on server as unsubscribed (do not delete!)
            for pod in allLocalPods where pod.isSubscribed && !serverSubscribedIds.contains(pod.id) {
                pod.isSubscribed = false
            }

            let combinedPods = pullResult.subscriptions + (pullResult.referenced_podcasts ?? [])
            for p in combinedPods {
                if let existing = podDict[p.id] {
                    existing.title = p.title
                    existing.feedUrl = p.feed_url
                    existing.artworkUrl = p.artwork_url
                    existing.isSubscribed = p.subscribed
                    existing.syncOrder = p.sync_order ?? "oldest_first"
                    existing.syncLimit = p.sync_limit ?? 5
                    existing.syncStartAfterGuid = p.sync_start_after_guid
                    existing.listenedCount = p.listened_count
                } else {
                    let newPod = PodcastItem(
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
                    modelContext.insert(newPod)
                    podDict[p.id] = newPod
                }
            }

            await Task.yield()

            // 4. Batch upsert Journal Entries FIRST so we know every finished/skipped GUID
            let allLocalJournal = (try? modelContext.fetch(FetchDescriptor<JournalEntryItem>())) ?? []
            var journalDict: [Int: JournalEntryItem] = [:]
            for entry in allLocalJournal {
                journalDict[entry.id] = entry
            }

            for j in pullResult.journal_entries {
                let isSkip = j.is_skipped || j.completion_type == "skipped"
                let playedDate: Date
                if let pStr = j.played_at, let parsed = Self.parseServerDate(pStr) {
                    playedDate = parsed
                } else if let existing = journalDict[j.id] {
                    playedDate = existing.playedAt
                } else {
                    playedDate = Date.distantPast
                }

                if let existing = journalDict[j.id] {
                    existing.completionType = isSkip ? "skipped" : (j.completion_type ?? "finished")
                    existing.isSkipped = isSkip
                    existing.rating = j.rating
                    existing.personalNote = j.personal_note
                    existing.episodeDurationSecs = j.episode_duration_secs
                    existing.timeListenedSecs = j.time_listened_secs
                    existing.playedAt = playedDate
                    existing.isSynced = true
                } else {
                    let newJournal = JournalEntryItem(
                        id: j.id,
                        podcastId: j.podcast_id,
                        podcastTitle: j.podcast_title ?? "Podcast",
                        podcastArtworkUrl: j.podcast_artwork_url,
                        episodeGuid: j.episode_guid,
                        episodeTitle: j.episode_title ?? "Episode",
                        completionType: isSkip ? "skipped" : (j.completion_type ?? "finished"),
                        episodeDurationSecs: j.episode_duration_secs,
                        timeListenedSecs: j.time_listened_secs,
                        rating: j.rating,
                        personalNote: j.personal_note,
                        playedAt: playedDate,
                        isSkipped: isSkip,
                        isSynced: true
                    )
                    modelContext.insert(newJournal)
                    journalDict[j.id] = newJournal
                }
            }

            let finishedGuids = Set(
                journalDict.values
                    .filter { $0.isSkipped || $0.completionType == "finished" || $0.completionType == "skipped" }
                    .map(\.episodeGuid)
            )

            await Task.yield()

            // 5. Reconcile unified EpisodeProgress from server (clearing finished/skipped GUIDs)
            if let serverProgress = pullResult.episode_progress {
                AudioManager.shared.mergeServerProgress(serverProgress, finishedGuids: finishedGuids)
            } else {
                AudioManager.shared.mergeServerProgress([], finishedGuids: finishedGuids)
            }

            await Task.yield()

            // 6. Reconcile Queue items authoritatively by episodeGuid (handles empty server queue too!)
            let allLocalQueue = (try? modelContext.fetch(FetchDescriptor<QueueEpisodeItem>())) ?? []
            var localQueueByGuid: [String: QueueEpisodeItem] = [:]
            for item in allLocalQueue {
                localQueueByGuid[item.episodeGuid] = item
            }

            let serverGuids = Set(pullResult.queue_items.map(\.episode_guid))
            for (guid, localItem) in localQueueByGuid {
                if !serverGuids.contains(guid) || finishedGuids.contains(guid) {
                    modelContext.delete(localItem)
                }
            }

            for q in pullResult.queue_items {
                if finishedGuids.contains(q.episode_guid) { continue }
                let mergedProg = max(
                    q.progress_secs,
                    Int(AudioManager.shared.getSavedProgress(for: q.episode_guid) ?? 0)
                )
                if let existing = localQueueByGuid[q.episode_guid] {
                    existing.id = q.id
                    existing.position = q.position
                    existing.progressSecs = mergedProg
                    if let dur = q.duration_secs { existing.durationSecs = dur }
                    if let enc = q.enclosure_url { existing.enclosureUrl = enc }
                } else {
                    let queueItem = QueueEpisodeItem(
                        id: q.id,
                        podcastId: q.podcast_id,
                        podcastTitle: q.podcast_title ?? "Podcast",
                        podcastArtworkUrl: q.podcast_artwork_url,
                        episodeGuid: q.episode_guid,
                        episodeTitle: q.episode_title,
                        enclosureUrl: q.enclosure_url,
                        durationSecs: q.duration_secs,
                        position: q.position,
                        progressSecs: mergedProg
                    )
                    modelContext.insert(queueItem)
                }
            }

            await Task.yield()

            // 7. Pull fresh Inbox episodes
            let inboxData = try await APIClient.shared.fetchInbox()
            let allLocalInbox = (try? modelContext.fetch(FetchDescriptor<NewEpisodeItem>())) ?? []
            for item in allLocalInbox {
                modelContext.delete(item)
            }
            for inb in inboxData {
                let pubDate: Date? = Self.parseServerDate(inb.pub_date)
                let newInb = NewEpisodeItem(
                    id: inb.id,
                    podcastId: inb.podcast_id,
                    podcastTitle: inb.podcast_title ?? "Podcast",
                    podcastArtworkUrl: inb.podcast_artwork_url,
                    episodeGuid: inb.episode_guid,
                    title: inb.title,
                    episodeDescription: inb.description,
                    enclosureUrl: inb.enclosure_url,
                    durationSecs: inb.duration_secs,
                    pubDate: pubDate,
                    isDismissed: inb.is_dismissed,
                    isQueued: inb.is_queued || serverGuids.contains(inb.episode_guid)
                )
                modelContext.insert(newInb)
            }

            try modelContext.save()
            QueueManager.shared.pruneCompletedEpisodes(modelContext: modelContext)
            lastSyncTime = Date()
            UserDefaults.standard.set(pullResult.sync_token, forKey: kLastSyncTokenKey)
        } catch {
            print("Background sync finished with notice: \(error.localizedDescription)")
            syncError = error.localizedDescription
        }
    }

    @MainActor
    public func recordPlaybackFinished(
        episode: PlayableEpisode,
        timeListened: Double,
        completionType: String = "finished",
        modelContext: ModelContext
    ) {
        let epGuid = episode.episodeGuid

        // Clear unified saved progress immediately
        AudioManager.shared.clearSavedProgress(for: epGuid)

        // Update or insert local journal entry
        var jDesc = FetchDescriptor<JournalEntryItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        jDesc.fetchLimit = 1
        let journalEntry: JournalEntryItem
        if let existing = try? modelContext.fetch(jDesc).first {
            existing.completionType = completionType
            existing.isSkipped = (completionType == "skipped")
            existing.timeListenedSecs = Int(timeListened)
            existing.playedAt = Date()
            existing.isSynced = false
            journalEntry = existing
        } else {
            let entry = JournalEntryItem(
                id: Int.random(in: 100_000...999_999),
                podcastId: episode.podcastId,
                podcastTitle: episode.podcastTitle,
                podcastArtworkUrl: episode.podcastArtworkUrl,
                episodeGuid: epGuid,
                episodeTitle: episode.episodeTitle,
                completionType: completionType,
                episodeDurationSecs: episode.durationSecs,
                timeListenedSecs: Int(timeListened),
                playedAt: Date(),
                isSkipped: completionType == "skipped",
                isSynced: false
            )
            modelContext.insert(entry)
            journalEntry = entry
        }

        // Remove from Queue everywhere (even if played outside the queue!)
        QueueManager.shared.remove(episodeGuid: epGuid, modelContext: modelContext)

        // Remove from local Inbox
        let inbDesc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        if let inb = try? modelContext.fetch(inbDesc).first {
            modelContext.delete(inb)
        }

        // Update local cached episodes for instant UI reflection in PodcastDetailView & Inbox Flow
        if episode.podcastId > 0,
           var cached = EpisodeCacheManager.shared.getCachedEpisodes(for: episode.podcastId),
           let idx = cached.firstIndex(where: { $0.guid == epGuid }) {
            let old = cached[idx]
            let isSkip = (completionType == "skipped")
            cached[idx] = APIEpisode(
                guid: old.guid,
                title: old.title,
                description: old.description,
                pub_date: old.pub_date,
                link: old.link,
                enclosure_url: old.enclosure_url,
                duration_secs: old.duration_secs,
                played: !isSkip,
                skipped: isSkip,
                completion_type: completionType,
                played_at: ISO8601DateFormatter().string(from: Date()),
                rating: old.rating,
                is_queued: false,
                progress_secs: 0,
                progress_updated_at: nil
            )
            EpisodeCacheManager.shared.saveEpisodes(cached, for: episode.podcastId)
        }

        try? modelContext.save()

        // Lazily ensure podcast ID if unsubscribed, clear remote progress, and push immediately
        Task(priority: .utility) { @MainActor in
            let resolvedPodId = await QueueManager.shared.ensurePodcastId(
                podcastId: episode.podcastId,
                feedUrl: episode.feedUrl,
                title: episode.podcastTitle,
                artworkUrl: episode.podcastArtworkUrl,
                modelContext: modelContext
            )
            if resolvedPodId > 0 {
                if journalEntry.podcastId != resolvedPodId {
                    journalEntry.podcastId = resolvedPodId
                    try? modelContext.save()
                }
                try? await APIClient.shared.clearEpisodeProgress(podcastId: resolvedPodId, episodeGuid: epGuid)
            }
            await sync(modelContext: modelContext, force: true)
        }
    }
}
