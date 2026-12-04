import Foundation
import SwiftData
import SwiftUI

@Observable
public final class SyncManager {
    public static let shared = SyncManager()

    public var isSyncing: Bool = false
    public var lastSyncTime: Date?
    public var syncError: String?

    @ObservationIgnored private let kLastSyncTokenKey = "polarr_last_sync_token"

    // MARK: - Cached Thread-Safe Date Formatters (avoids thousands of Foundation allocations per second)
    private static let dateLock = NSLock()
    private static let parsedDateCache: NSCache<NSString, NSDate> = {
        let c = NSCache<NSString, NSDate>()
        c.countLimit = 4000
        return c
    }()
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let fallbackFormatters: [DateFormatter] = {
        let formats = [
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSSZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSS",
            "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd HH:mm:ss.SSSSSS",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd"
        ]
        return formats.map { fmt in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(secondsFromGMT: 0)
            df.dateFormat = fmt
            return df
        }
    }()

    private init() {}

    public static func formatISO8601(_ date: Date) -> String {
        dateLock.lock()
        defer { dateLock.unlock() }
        return isoStandard.string(from: date)
    }

    public static func parseServerDate(_ str: String?) -> Date? {
        guard let raw = str else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let key = NSString(string: trimmed)
        if let cached = parsedDateCache.object(forKey: key) {
            return cached as Date
        }

        dateLock.lock()
        var parsed: Date? = isoFractional.date(from: trimmed) ?? isoStandard.date(from: trimmed)
        if parsed == nil {
            for df in fallbackFormatters {
                if let d = df.date(from: trimmed) {
                    parsed = d
                    break
                }
            }
        }
        dateLock.unlock()

        if let d = parsed {
            parsedDateCache.setObject(d as NSDate, forKey: key)
        }
        return parsed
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
                    "updated_at": Self.formatISO8601(pr.updatedAt)
                ]
                if let dur = pr.durationSecs {
                    dict["duration_secs"] = Int(dur)
                }
                return dict
            }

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
                        "played_at": Self.formatISO8601(entry.playedAt)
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

            // 4. Batch upsert Journal Entries safely (reconciling temp random IDs by episodeGuid)
            let allLocalJournal = (try? modelContext.fetch(FetchDescriptor<JournalEntryItem>())) ?? []
            var journalById: [Int: JournalEntryItem] = [:]
            var tempJournalByGuid: [String: JournalEntryItem] = [:]
            for entry in allLocalJournal {
                journalById[entry.id] = entry
                if entry.id >= 100_000 {
                    tempJournalByGuid[entry.episodeGuid] = entry
                }
            }

            var deletedAnyTempJournal = false
            for j in pullResult.journal_entries {
                if let temp = tempJournalByGuid[j.episode_guid], temp.id != j.id {
                    modelContext.delete(temp)
                    journalById.removeValue(forKey: temp.id)
                    tempJournalByGuid.removeValue(forKey: j.episode_guid)
                    deletedAnyTempJournal = true
                }
            }
            if deletedAnyTempJournal {
                try? modelContext.save()
            }

            for (idx, j) in pullResult.journal_entries.enumerated() {
                if idx > 0 && idx % 150 == 0 {
                    await Task.yield()
                }
                let isSkip = j.is_skipped || j.completion_type == "skipped"
                let playedDate: Date
                if let pStr = j.played_at, let parsed = Self.parseServerDate(pStr) {
                    playedDate = parsed
                } else if let existing = journalById[j.id] {
                    playedDate = existing.playedAt
                } else {
                    playedDate = Date.distantPast
                }

                if let existing = journalById[j.id] {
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
                    journalById[j.id] = newJournal
                }
            }

            let finishedGuids = Set(
                journalById.values
                    .filter { $0.isSkipped || $0.completionType == "finished" || $0.completionType == "skipped" }
                    .map(\.episodeGuid)
            )

            await Task.yield()

            // 5. Reconcile unified EpisodeProgress from server
            AudioManager.shared.mergeServerProgress(pullResult.episode_progress ?? [], finishedGuids: finishedGuids)

            await Task.yield()

            // 6. Safely reconcile Queue items without @Attribute(.unique) ID collisions
            let allLocalQueue = (try? modelContext.fetch(FetchDescriptor<QueueEpisodeItem>())) ?? []
            var localQueueById: [Int: QueueEpisodeItem] = [:]
            var localQueueByGuid: [String: QueueEpisodeItem] = [:]
            for item in allLocalQueue {
                localQueueById[item.id] = item
                localQueueByGuid[item.episodeGuid] = item
            }

            let validServerQueue = pullResult.queue_items.filter { !finishedGuids.contains($0.episode_guid) }
            let serverGuids = Set(validServerQueue.map(\.episode_guid))
            let serverIds = Set(validServerQueue.map(\.id))

            // Step 6a: Delete items that are no longer on server, finished, or have a conflicting local temp ID
            var queueDeletes = false
            for localItem in allLocalQueue {
                let guidRemoved = !serverGuids.contains(localItem.episodeGuid)
                let finished = finishedGuids.contains(localItem.episodeGuid)
                let idMismatch = serverGuids.contains(localItem.episodeGuid) && !serverIds.contains(localItem.id)
                if guidRemoved || finished || idMismatch {
                    modelContext.delete(localItem)
                    localQueueById.removeValue(forKey: localItem.id)
                    localQueueByGuid.removeValue(forKey: localItem.episodeGuid)
                    queueDeletes = true
                }
            }
            if queueDeletes {
                try? modelContext.save()
            }

            // Step 6b: Upsert server queue items cleanly by unique ID
            for q in validServerQueue {
                let mergedProg = max(
                    q.progress_secs,
                    Int(AudioManager.shared.getSavedProgress(for: q.episode_guid) ?? 0)
                )
                if let existing = localQueueById[q.id] {
                    existing.podcastId = q.podcast_id
                    existing.podcastTitle = q.podcast_title ?? existing.podcastTitle
                    existing.podcastArtworkUrl = q.podcast_artwork_url ?? existing.podcastArtworkUrl
                    existing.episodeGuid = q.episode_guid
                    existing.episodeTitle = q.episode_title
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
                    localQueueById[q.id] = queueItem
                }
            }

            await Task.yield()

            // 7. Upsert Inbox episodes IN-PLACE by unique ID (prevents SwiftData unique constraint & deleted-fault crashes!)
            let inboxData = try await APIClient.shared.fetchInbox()
            let allLocalInbox = (try? modelContext.fetch(FetchDescriptor<NewEpisodeItem>())) ?? []
            var inboxById: [Int: NewEpisodeItem] = [:]
            for item in allLocalInbox {
                inboxById[item.id] = item
            }

            let serverInboxIds = Set(inboxData.map(\.id))
            var inboxDeletes = false
            for item in allLocalInbox where !serverInboxIds.contains(item.id) {
                modelContext.delete(item)
                inboxById.removeValue(forKey: item.id)
                inboxDeletes = true
            }
            if inboxDeletes {
                try? modelContext.save()
            }

            for inb in inboxData {
                let pubDate: Date? = Self.parseServerDate(inb.pub_date)
                let queuedFlag = inb.is_queued || serverGuids.contains(inb.episode_guid)
                if let existing = inboxById[inb.id] {
                    existing.podcastId = inb.podcast_id
                    existing.podcastTitle = inb.podcast_title ?? existing.podcastTitle
                    existing.podcastArtworkUrl = inb.podcast_artwork_url
                    existing.episodeGuid = inb.episode_guid
                    existing.title = inb.title
                    existing.episodeDescription = inb.description
                    existing.enclosureUrl = inb.enclosure_url
                    existing.durationSecs = inb.duration_secs
                    existing.pubDate = pubDate
                    existing.isDismissed = inb.is_dismissed
                    existing.isQueued = queuedFlag
                } else {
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
                        isQueued: queuedFlag
                    )
                    modelContext.insert(newInb)
                    inboxById[inb.id] = newInb
                }
            }

            try modelContext.save()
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

        AudioManager.shared.clearSavedProgress(for: epGuid)

        var jDesc = FetchDescriptor<JournalEntryItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        jDesc.fetchLimit = 1
        if let existing = try? modelContext.fetch(jDesc).first {
            existing.completionType = completionType
            existing.isSkipped = (completionType == "skipped")
            existing.timeListenedSecs = Int(timeListened)
            existing.playedAt = Date()
            existing.isSynced = false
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
        }

        QueueManager.shared.remove(episodeGuid: epGuid, modelContext: modelContext)

        let inbDesc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        if let inb = try? modelContext.fetch(inbDesc).first {
            modelContext.delete(inb)
        }

        if episode.podcastId > 0,
           var cached = EpisodeCacheManager.shared.getCachedEpisodes(for: episode.podcastId, allowDiskRead: false),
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
                played_at: Self.formatISO8601(Date()),
                rating: old.rating,
                is_queued: false,
                progress_secs: 0,
                progress_updated_at: nil
            )
            EpisodeCacheManager.shared.saveEpisodes(cached, for: episode.podcastId)
        }

        try? modelContext.save()

        Task(priority: .utility) { @MainActor in
            let resolvedPodId = await QueueManager.shared.ensurePodcastId(
                podcastId: episode.podcastId,
                feedUrl: episode.feedUrl,
                title: episode.podcastTitle,
                artworkUrl: episode.podcastArtworkUrl,
                modelContext: modelContext
            )
            if resolvedPodId > 0 {
                var refetchDesc = FetchDescriptor<JournalEntryItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
                refetchDesc.fetchLimit = 1
                if let liveEntry = try? modelContext.fetch(refetchDesc).first, liveEntry.podcastId != resolvedPodId {
                    liveEntry.podcastId = resolvedPodId
                    try? modelContext.save()
                }
                try? await APIClient.shared.clearEpisodeProgress(podcastId: resolvedPodId, episodeGuid: epGuid)
            }
            await sync(modelContext: modelContext, force: true)
        }
    }
}
