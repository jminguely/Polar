import Foundation
import CloudKit
import SwiftData
import SwiftUI

/// CloudKit-native feed refresh & local data coordinator.
/// - Checks iCloud account status (`CKContainer.accountStatus()`).
/// - Runs deterministic deduplication (`CloudKitDeduplicator`).
/// - Reconciles `EpisodeProgressItem` (CloudKit) with `AudioManager.shared.episodeProgressMap`.
/// - Refreshes subscribed RSS feeds concurrently on-device using `ETag` / `304` conditional caching,
///   updating `EpisodeCacheManager` and `NewEpisodeItem` (Inbox) while honoring CloudKit-synced `DismissedEpisodeItem`s.
@Observable
public final class SyncManager {
    public static let shared = SyncManager()

    public var isSyncing: Bool = false
    public var lastSyncTime: Date?
    public var syncError: String?
    public var iCloudStatusLabel: String = "Checking iCloud…"
    public var isICloudAvailable: Bool = false

    @ObservationIgnored private var pendingSyncRequested: Bool = false
    @ObservationIgnored private var pendingForceSync: Bool = false

    // MARK: - Cached Thread-Safe Date Formatters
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

    // MARK: - iCloud Account Status

    @MainActor
    public func refreshICloudAccountStatus() async {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            iCloudStatusLabel = "iCloud Active"
            isICloudAvailable = true
            return
        }
        #endif
        guard FileManager.default.ubiquityIdentityToken != nil else {
            iCloudStatusLabel = "Not Signed Into iCloud"
            isICloudAvailable = false
            return
        }
        do {
            let status = try await CKContainer(identifier: PolarApp.cloudKitContainerIdentifier).accountStatus()
            switch status {
            case .available:
                iCloudStatusLabel = "iCloud Active"
                isICloudAvailable = true
            case .noAccount:
                iCloudStatusLabel = "Not Signed Into iCloud"
                isICloudAvailable = false
            case .restricted:
                iCloudStatusLabel = "iCloud Restricted"
                isICloudAvailable = false
            case .temporarilyUnavailable:
                iCloudStatusLabel = "iCloud Temporarily Unavailable"
                isICloudAvailable = false
            case .couldNotDetermine:
                iCloudStatusLabel = "Local Only"
                isICloudAvailable = false
            @unknown default:
                iCloudStatusLabel = "Local Only"
                isICloudAvailable = false
            }
        } catch {
            iCloudStatusLabel = "Local Only"
            isICloudAvailable = false
        }
    }

    // MARK: - CloudKit Progress Sync Bridge

    @MainActor
    public func reconcileProgress(modelContext: ModelContext) {
        let journal = (try? modelContext.fetch(FetchDescriptor<JournalEntryItem>())) ?? []
        let finishedGuids = Set(
            journal
                .filter { $0.isSkipped || $0.completionType == "finished" || $0.completionType == "skipped" }
                .map(\.episodeGuid)
        )

        let cloudProgress = (try? modelContext.fetch(FetchDescriptor<EpisodeProgressItem>())) ?? []

        // 1. Prune finished episodes from CloudKit EpisodeProgressItem & pull cloud -> AudioManager
        var remoteDTOs: [APIEpisodeProgress] = []
        var cloudByGuid: [String: EpisodeProgressItem] = [:]
        var changed = false

        for item in cloudProgress {
            if finishedGuids.contains(item.episodeGuid) {
                modelContext.delete(item)
                changed = true
                continue
            }
            cloudByGuid[item.episodeGuid] = item
            if item.progressSecs > 5 {
                remoteDTOs.append(
                    APIEpisodeProgress(
                        podcast_id: item.podcastId,
                        episode_guid: item.episodeGuid,
                        progress_secs: Int(item.progressSecs),
                        duration_secs: item.durationSecs.map(Int.init),
                        updated_at: Self.formatISO8601(item.updatedAt)
                    )
                )
            }
        }

        AudioManager.shared.mergeServerProgress(remoteDTOs, finishedGuids: finishedGuids)

        // 2. Push newer local AudioManager progress -> CloudKit EpisodeProgressItem
        for (guid, entry) in AudioManager.shared.episodeProgressMap {
            guard !finishedGuids.contains(guid), entry.progressSecs > 5 else { continue }
            if let existing = cloudByGuid[guid] {
                if entry.updatedAt > existing.updatedAt || abs(entry.progressSecs - existing.progressSecs) > 5 {
                    if entry.updatedAt >= existing.updatedAt {
                        existing.progressSecs = entry.progressSecs
                        existing.durationSecs = entry.durationSecs ?? existing.durationSecs
                        existing.updatedAt = entry.updatedAt
                        if existing.podcastId <= 0 && entry.podcastId > 0 {
                            existing.podcastId = entry.podcastId
                        }
                        changed = true
                    }
                }
            } else {
                let item = EpisodeProgressItem(
                    podcastId: entry.podcastId,
                    episodeGuid: guid,
                    progressSecs: entry.progressSecs,
                    durationSecs: entry.durationSecs,
                    updatedAt: entry.updatedAt
                )
                modelContext.insert(item)
                changed = true
            }
        }

        if changed {
            try? modelContext.save()
        }
    }

    @MainActor
    public func saveProgressToCloud(
        podcastId: Int,
        episodeGuid: String,
        progressSecs: Double,
        durationSecs: Double?,
        modelContext: ModelContext
    ) {
        guard progressSecs > 5 else { return }
        let targetGuid = episodeGuid
        var desc = FetchDescriptor<EpisodeProgressItem>(predicate: #Predicate { $0.episodeGuid == targetGuid })
        desc.fetchLimit = 1
        let now = Date()

        if let existing = try? modelContext.fetch(desc).first {
            existing.progressSecs = progressSecs
            if let dur = durationSecs { existing.durationSecs = dur }
            if existing.podcastId <= 0 && podcastId > 0 { existing.podcastId = podcastId }
            existing.updatedAt = now
        } else {
            let item = EpisodeProgressItem(
                podcastId: podcastId,
                episodeGuid: targetGuid,
                progressSecs: progressSecs,
                durationSecs: durationSecs,
                updatedAt: now
            )
            modelContext.insert(item)
        }
        QueueManager.shared.syncProgressLocally(for: targetGuid, progressSecs: Int(progressSecs), modelContext: modelContext)
        try? modelContext.save()
    }

    @MainActor
    public func clearProgressInCloud(episodeGuid: String, modelContext: ModelContext) {
        let targetGuid = episodeGuid
        let desc = FetchDescriptor<EpisodeProgressItem>(predicate: #Predicate { $0.episodeGuid == targetGuid })
        if let items = try? modelContext.fetch(desc) {
            for item in items {
                modelContext.delete(item)
            }
            try? modelContext.save()
        }
    }

    // MARK: - Full Feed Refresh & CloudKit Reconciliation

    @MainActor
    public func sync(modelContext: ModelContext, force: Bool = false) async {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return
        }
        #endif

        if isSyncing {
            pendingSyncRequested = true
            if force { pendingForceSync = true }
            return
        }

        if !force, let last = lastSyncTime, Date().timeIntervalSince(last) < 60 {
            // Still run fast local dedup & progress reconciliation without re-fetching RSS
            CloudKitDeduplicator.deduplicateAll(in: modelContext)
            reconcileProgress(modelContext: modelContext)
            return
        }

        isSyncing = true
        syncError = nil
        var succeeded = false
        defer {
            isSyncing = false
            if pendingSyncRequested && succeeded {
                let nextForce = pendingForceSync
                pendingSyncRequested = false
                pendingForceSync = false
                Task { @MainActor in
                    await self.sync(modelContext: modelContext, force: nextForce)
                }
            } else if !succeeded {
                pendingSyncRequested = false
                pendingForceSync = false
            }
        }

        await refreshICloudAccountStatus()
        CloudKitDeduplicator.deduplicateAll(in: modelContext)
        reconcileProgress(modelContext: modelContext)
        QueueManager.shared.pruneCompletedEpisodes(modelContext: modelContext)

        let subscribed = ((try? modelContext.fetch(FetchDescriptor<PodcastItem>())) ?? [])
            .filter { $0.isSubscribed && !$0.feedUrl.isEmpty }

        // Update listenedCount per podcast from CloudKit journal
        let allJournal = (try? modelContext.fetch(FetchDescriptor<JournalEntryItem>())) ?? []
        var finishedGuids = Set<String>()
        var listenedCountByPod: [Int: Int] = [:]
        for entry in allJournal {
            let isSkip = entry.isSkipped || entry.completionType == "skipped"
            if isSkip || entry.completionType == "finished" {
                finishedGuids.insert(entry.episodeGuid)
            }
            if !isSkip {
                listenedCountByPod[entry.podcastId, default: 0] += 1
            }
        }
        for pod in subscribed {
            let count = listenedCountByPod[pod.id] ?? 0
            if count > pod.listenedCount {
                pod.listenedCount = count
            }
        }

        guard !subscribed.isEmpty else {
            try? modelContext.save()
            succeeded = true
            lastSyncTime = Date()
            return
        }

        // Snapshot feed descriptors for concurrent off-main-actor fetching
        struct FeedJob: Sendable {
            let podcastId: Int
            let feedUrl: String
            let etag: String?
            let lastModified: String?
        }

        let jobs = subscribed.map {
            FeedJob(
                podcastId: $0.id,
                feedUrl: $0.feedUrl,
                etag: force ? nil : $0.feedETag,
                lastModified: force ? nil : $0.feedLastModified
            )
        }

        var fetchedFeeds: [Int: ParsedRSSFeed] = [:]
        var errorCount = 0

        await withTaskGroup(of: (Int, Result<RSSFetchResult, Error>).self) { group in
            for job in jobs {
                group.addTask {
                    do {
                        let res = try await RSSFeedService.shared.fetchFeed(
                            urlString: job.feedUrl,
                            etag: job.etag,
                            lastModified: job.lastModified
                        )
                        return (job.podcastId, .success(res))
                    } catch {
                        return (job.podcastId, .failure(error))
                    }
                }
            }

            for await (pid, result) in group {
                switch result {
                case .success(.updated(let parsed)):
                    fetchedFeeds[pid] = parsed
                case .success(.notModified):
                    break
                case .failure:
                    errorCount += 1
                }
            }
        }

        let dismissedGuids = Set(
            ((try? modelContext.fetch(FetchDescriptor<DismissedEpisodeItem>())) ?? []).map(\.episodeGuid)
        )
        let queuedGuids = Set(
            ((try? modelContext.fetch(FetchDescriptor<QueueEpisodeItem>())) ?? []).map(\.episodeGuid)
        )
        let allInbox = (try? modelContext.fetch(FetchDescriptor<NewEpisodeItem>())) ?? []
        var inboxByGuid: [String: NewEpisodeItem] = [:]
        for item in allInbox {
            inboxByGuid[item.episodeGuid] = item
            // Ensure inbox reflects CloudKit-synced dismissals & finished state
            if finishedGuids.contains(item.episodeGuid) || dismissedGuids.contains(item.episodeGuid) {
                item.isDismissed = true
                item.isQueued = false
            } else {
                item.isQueued = queuedGuids.contains(item.episodeGuid)
            }
        }

        let inboxCutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date.distantPast
        let podsById = Dictionary(uniqueKeysWithValues: subscribed.map { ($0.id, $0) })

        for (pid, parsed) in fetchedFeeds {
            guard let pod = podsById[pid] else { continue }
            if !parsed.title.isEmpty && pod.title.isEmpty { pod.title = parsed.title }
            if let art = parsed.artworkUrl, !art.isEmpty { pod.artworkUrl = art }
            if let auth = parsed.author, !auth.isEmpty { pod.author = auth }
            if let desc = parsed.description, !desc.isEmpty { pod.podcastDescription = desc }
            if let web = parsed.websiteUrl, !web.isEmpty { pod.websiteUrl = web }
            pod.feedETag = parsed.etag
            pod.feedLastModified = parsed.lastModified

            EpisodeCacheManager.shared.saveEpisodes(parsed.episodes, for: pid)

            // Surface recent episodes (up to syncLimit / 5 recent within 30 days) into New Releases Inbox
            let recentSlice = parsed.episodes.prefix(max(3, min(pod.syncLimit, 10)))
            for ep in recentSlice {
                let pubDate = Self.parseServerDate(ep.pub_date)
                if let pubDate, pubDate < inboxCutoff {
                    continue
                }
                let alreadyHandled = finishedGuids.contains(ep.guid) || dismissedGuids.contains(ep.guid)
                if let existing = inboxByGuid[ep.guid] {
                    existing.title = ep.title
                    existing.podcastTitle = pod.title
                    existing.podcastArtworkUrl = pod.artworkUrl
                    existing.episodeDescription = ep.description
                    existing.enclosureUrl = ep.enclosure_url
                    existing.durationSecs = ep.durationSecs
                    existing.pubDate = pubDate
                    if alreadyHandled {
                        existing.isDismissed = true
                        existing.isQueued = false
                    } else {
                        existing.isQueued = queuedGuids.contains(ep.guid)
                    }
                } else if !alreadyHandled {
                    let newInb = NewEpisodeItem(
                        podcastId: pid,
                        podcastTitle: pod.title,
                        podcastArtworkUrl: pod.artworkUrl,
                        episodeGuid: ep.guid,
                        title: ep.title,
                        episodeDescription: ep.description,
                        enclosureUrl: ep.enclosure_url,
                        durationSecs: ep.durationSecs,
                        pubDate: pubDate,
                        isDismissed: false,
                        isQueued: queuedGuids.contains(ep.guid),
                        discoveredAt: pubDate ?? Date()
                    )
                    modelContext.insert(newInb)
                    inboxByGuid[ep.guid] = newInb
                }
            }
        }

        try? modelContext.save()
        if errorCount > 0 && errorCount == jobs.count {
            syncError = "Could not refresh RSS feeds (check network connection)"
        }
        succeeded = true
        lastSyncTime = Date()
    }

    // MARK: - Inbox Dismissals (CloudKit-Synced)

    @MainActor
    public func dismissInboxEpisode(id: Int, modelContext: ModelContext? = nil) {
        guard let ctx = modelContext else { return }
        let targetId = id
        var desc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.id == targetId })
        desc.fetchLimit = 1
        if let item = try? ctx.fetch(desc).first {
            item.isDismissed = true
            item.isQueued = false
            markGuidDismissed(podcastId: item.podcastId, episodeGuid: item.episodeGuid, modelContext: ctx)
            try? ctx.save()
        }
    }

    @MainActor
    public func undismissInboxEpisode(id: Int, modelContext: ModelContext? = nil) {
        guard let ctx = modelContext else { return }
        let targetId = id
        var desc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.id == targetId })
        desc.fetchLimit = 1
        if let item = try? ctx.fetch(desc).first {
            item.isDismissed = false
            removeGuidDismissed(episodeGuid: item.episodeGuid, modelContext: ctx)
            try? ctx.save()
        }
    }

    @MainActor
    private func markGuidDismissed(podcastId: Int, episodeGuid: String, modelContext: ModelContext) {
        let target = episodeGuid
        var desc = FetchDescriptor<DismissedEpisodeItem>(predicate: #Predicate { $0.episodeGuid == target })
        desc.fetchLimit = 1
        if (try? modelContext.fetch(desc).first) == nil {
            modelContext.insert(DismissedEpisodeItem(podcastId: podcastId, episodeGuid: target))
        }
    }

    @MainActor
    private func removeGuidDismissed(episodeGuid: String, modelContext: ModelContext) {
        let target = episodeGuid
        let desc = FetchDescriptor<DismissedEpisodeItem>(predicate: #Predicate { $0.episodeGuid == target })
        if let items = try? modelContext.fetch(desc) {
            for item in items {
                modelContext.delete(item)
            }
        }
    }

    // MARK: - Playback Finished / Skip / Unskip (100% Local + CloudKit)

    @MainActor
    public func recordPlaybackFinished(
        episode: PlayableEpisode,
        timeListened: Double,
        completionType: String = "finished",
        modelContext: ModelContext
    ) {
        let epGuid = episode.episodeGuid
        let resolvedPodId = episode.podcastId > 0
            ? episode.podcastId
            : (episode.feedUrl.map { PodcastItem.stableId(forFeedUrl: $0) } ?? 0)

        AudioManager.shared.clearSavedProgress(for: epGuid)
        clearProgressInCloud(episodeGuid: epGuid, modelContext: modelContext)

        var jDesc = FetchDescriptor<JournalEntryItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        jDesc.fetchLimit = 1
        if let existing = try? modelContext.fetch(jDesc).first {
            existing.completionType = completionType
            existing.isSkipped = (completionType == "skipped")
            existing.timeListenedSecs = Int(timeListened)
            existing.playedAt = Date()
            existing.isSynced = true
        } else {
            let entry = JournalEntryItem(
                podcastId: resolvedPodId,
                podcastTitle: episode.podcastTitle,
                podcastArtworkUrl: episode.podcastArtworkUrl,
                episodeGuid: epGuid,
                episodeTitle: episode.episodeTitle,
                completionType: completionType,
                episodeDurationSecs: episode.durationSecs,
                timeListenedSecs: Int(timeListened),
                playedAt: Date(),
                isSkipped: completionType == "skipped",
                isSynced: true
            )
            modelContext.insert(entry)
        }

        if completionType != "skipped", resolvedPodId > 0 {
            var podDesc = FetchDescriptor<PodcastItem>(predicate: #Predicate { $0.id == resolvedPodId })
            podDesc.fetchLimit = 1
            if let pod = try? modelContext.fetch(podDesc).first {
                pod.listenedCount += 1
            }
        }

        QueueManager.shared.remove(episodeGuid: epGuid, modelContext: modelContext)
        markGuidDismissed(podcastId: resolvedPodId, episodeGuid: epGuid, modelContext: modelContext)

        let inbDesc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        if let inboxMatches = try? modelContext.fetch(inbDesc) {
            for inb in inboxMatches {
                inb.isDismissed = true
                inb.isQueued = false
            }
        }

        updateCachedEpisodeState(
            podcastId: resolvedPodId,
            episodeGuid: epGuid,
            played: completionType != "skipped",
            skipped: completionType == "skipped",
            completionType: completionType
        )

        try? modelContext.save()
    }

    private func updateCachedEpisodeState(
        podcastId: Int,
        episodeGuid: String,
        played: Bool,
        skipped: Bool,
        completionType: String?
    ) {
        guard podcastId > 0,
              var cached = EpisodeCacheManager.shared.getCachedEpisodes(for: podcastId, allowDiskRead: false),
              let idx = cached.firstIndex(where: { $0.guid == episodeGuid }) else {
            return
        }
        let old = cached[idx]
        let isDone = played || skipped
        cached[idx] = APIEpisode(
            guid: old.guid,
            title: old.title,
            description: old.description,
            pub_date: old.pub_date,
            link: old.link,
            enclosure_url: old.enclosure_url,
            duration_secs: old.duration_secs,
            played: played,
            skipped: skipped,
            completion_type: completionType,
            played_at: isDone ? Self.formatISO8601(Date()) : nil,
            rating: old.rating,
            is_queued: isDone ? false : old.is_queued,
            progress_secs: isDone ? 0 : old.progress_secs,
            progress_updated_at: isDone ? nil : old.progress_updated_at
        )
        EpisodeCacheManager.shared.saveEpisodes(cached, for: podcastId)
    }

    @MainActor
    public func skipEpisode(
        episode: PlayableEpisode,
        inboxItemId: Int? = nil,
        modelContext: ModelContext
    ) {
        let epGuid = episode.episodeGuid
        let resolvedPodId = episode.podcastId > 0
            ? episode.podcastId
            : (episode.feedUrl.map { PodcastItem.stableId(forFeedUrl: $0) } ?? 0)

        AudioManager.shared.stopIfPlaying(episodeGuid: epGuid, autoAdvance: true)
        AudioManager.shared.clearSavedProgress(for: epGuid)
        clearProgressInCloud(episodeGuid: epGuid, modelContext: modelContext)
        QueueManager.shared.remove(episodeGuid: epGuid, modelContext: modelContext)
        markGuidDismissed(podcastId: resolvedPodId, episodeGuid: epGuid, modelContext: modelContext)

        var jDesc = FetchDescriptor<JournalEntryItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        jDesc.fetchLimit = 1
        if let existing = try? modelContext.fetch(jDesc).first {
            existing.completionType = "skipped"
            existing.isSkipped = true
            existing.timeListenedSecs = 0
            existing.playedAt = Date()
            existing.isSynced = true
        } else {
            let entry = JournalEntryItem(
                podcastId: resolvedPodId,
                podcastTitle: episode.podcastTitle,
                podcastArtworkUrl: episode.podcastArtworkUrl,
                episodeGuid: epGuid,
                episodeTitle: episode.episodeTitle,
                completionType: "skipped",
                episodeDurationSecs: episode.durationSecs,
                timeListenedSecs: 0,
                playedAt: Date(),
                isSkipped: true,
                isSynced: true
            )
            modelContext.insert(entry)
        }

        let inbDesc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        if let inboxMatches = try? modelContext.fetch(inbDesc) {
            for inb in inboxMatches {
                inb.isDismissed = true
                inb.isQueued = false
            }
        }
        if let inboxId = inboxItemId {
            let idDesc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.id == inboxId })
            if let byId = try? modelContext.fetch(idDesc).first {
                byId.isDismissed = true
                byId.isQueued = false
            }
        }

        updateCachedEpisodeState(
            podcastId: resolvedPodId,
            episodeGuid: epGuid,
            played: false,
            skipped: true,
            completionType: "skipped"
        )
        try? modelContext.save()
    }

    @MainActor
    public func unskipEpisode(
        podcastId: Int?,
        feedUrl: String? = nil,
        podcastTitle: String = "",
        podcastArtworkUrl: String? = nil,
        episodeGuid: String,
        inboxItemId: Int? = nil,
        modelContext: ModelContext
    ) {
        let epGuid = episodeGuid

        let jDesc = FetchDescriptor<JournalEntryItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
        if let entries = try? modelContext.fetch(jDesc) {
            for entry in entries where entry.isSkipped || entry.completionType == "skipped" {
                modelContext.delete(entry)
            }
        }

        removeGuidDismissed(episodeGuid: epGuid, modelContext: modelContext)

        if let inboxId = inboxItemId {
            let idDesc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.id == inboxId })
            if let item = try? modelContext.fetch(idDesc).first {
                item.isDismissed = false
            }
        }

        let resolvedPid = (podcastId ?? 0) > 0
            ? podcastId!
            : (feedUrl.map { PodcastItem.stableId(forFeedUrl: $0) } ?? 0)
        if resolvedPid > 0 {
            updateCachedEpisodeState(
                podcastId: resolvedPid,
                episodeGuid: epGuid,
                played: false,
                skipped: false,
                completionType: nil
            )
        }
        try? modelContext.save()
    }
}
