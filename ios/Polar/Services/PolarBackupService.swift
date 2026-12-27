import Foundation
import SwiftData

/// Portable open-format backup & migration service for Polar CloudKit v2.
/// Supports full JSON backup/restore (100% compatible with `scripts/export_sqlite_to_polar_json.py`
/// and `GET /api/v1/sync/export`) as well as standard OPML 2.0 subscription import/export.
@MainActor
public enum PolarBackupService {
    public struct BackupDocument: Codable {
        public let format: String
        public let version: Int
        public let exported_at: String
        public let podcasts: [BackupPodcast]
        public let journal_entries: [BackupJournalEntry]
        public let episode_progress: [BackupProgress]
        public let queue_items: [BackupQueueItem]
        public let playlists: [BackupPlaylist]
        public let dismissed_episodes: [BackupDismissed]
    }

    public struct BackupPodcast: Codable {
        public let id: Int
        public let title: String
        public let feed_url: String
        public let artwork_url: String?
        public let itunes_id: String?
        public let website_url: String?
        public let subscribed: Bool
        public let sync_order: String?
        public let sync_limit: Int?
        public let sync_start_after_guid: String?
        public let created_at: String?
        public let listened_count: Int?
    }

    public struct BackupBookmark: Codable {
        public let id: Int?
        public let timestamp_secs: Int
        public let label: String
        public let created_at: String?
    }

    public struct BackupJournalEntry: Codable {
        public let id: Int?
        public let podcast_id: Int
        public let podcast_title: String?
        public let podcast_artwork_url: String?
        public let episode_guid: String
        public let episode_title: String?
        public let completion_type: String?
        public let is_skipped: Bool?
        public let episode_duration_secs: Int?
        public let time_listened_secs: Int?
        public let rating: Int?
        public let personal_note: String?
        public let played_at: String?
        public let bookmarks: [BackupBookmark]?
    }

    public struct BackupProgress: Codable {
        public let podcast_id: Int
        public let episode_guid: String
        public let progress_secs: Double
        public let duration_secs: Int?
        public let updated_at: String?
    }

    public struct BackupQueueItem: Codable {
        public let id: Int?
        public let podcast_id: Int
        public let podcast_title: String?
        public let podcast_artwork_url: String?
        public let episode_guid: String
        public let episode_title: String
        public let enclosure_url: String?
        public let duration_secs: Int?
        public let position: Int
        public let progress_secs: Int?
        public let added_at: String?
    }

    public struct BackupPlaylistEpisode: Codable {
        public let episode_guid: String
        public let episode_title: String
        public let podcast_id: Int?
        public let podcast_title: String
        public let podcast_artwork_url: String?
        public let enclosure_url: String?
        public let duration_secs: Int?
        public let position: Int
        public let is_completed: Bool?
        public let added_at: String?
    }

    public struct BackupPlaylist: Codable {
        public let uuid: String
        public let title: String
        public let description: String?
        public let is_smart: Bool?
        public let smart_rules: String?
        public let auto_remove_finished: Bool?
        public let last_played_episode_guid: String?
        public let last_played_position_secs: Double?
        public let created_at: String?
        public let updated_at: String?
        public let episodes: [BackupPlaylistEpisode]?
    }

    public struct BackupDismissed: Codable {
        public let podcast_id: Int
        public let episode_guid: String
        public let dismissed_at: String?
    }

    public struct ImportSummary: Equatable {
        public let podcasts: Int
        public let journalEntries: Int
        public let progressItems: Int
        public let queueItems: Int
        public let playlists: Int
        public let dismissedItems: Int
    }

    // MARK: - JSON Export

    public static func exportJSON(modelContext: ModelContext) throws -> Data {
        let podcasts = (try? modelContext.fetch(FetchDescriptor<PodcastItem>())) ?? []
        let journal = (try? modelContext.fetch(FetchDescriptor<JournalEntryItem>())) ?? []
        let progress = (try? modelContext.fetch(FetchDescriptor<EpisodeProgressItem>())) ?? []
        let queue = (try? modelContext.fetch(FetchDescriptor<QueueEpisodeItem>(sortBy: [SortDescriptor(\.position)]))) ?? []
        let playlists = (try? modelContext.fetch(FetchDescriptor<PlaylistItem>())) ?? []
        let playlistEps = (try? modelContext.fetch(FetchDescriptor<PlaylistEpisodeItem>())) ?? []
        let dismissed = (try? modelContext.fetch(FetchDescriptor<DismissedEpisodeItem>())) ?? []

        let epsByPlaylist = Dictionary(grouping: playlistEps, by: \.playlistId)

        let doc = BackupDocument(
            format: "polar-backup",
            version: 1,
            exported_at: SyncManager.formatISO8601(Date()),
            podcasts: podcasts.map { p in
                BackupPodcast(
                    id: p.id,
                    title: p.title,
                    feed_url: p.feedUrl,
                    artwork_url: p.artworkUrl,
                    itunes_id: p.itunesId,
                    website_url: p.websiteUrl,
                    subscribed: p.isSubscribed,
                    sync_order: p.syncOrder,
                    sync_limit: p.syncLimit,
                    sync_start_after_guid: p.syncStartAfterGuid,
                    created_at: SyncManager.formatISO8601(p.createdAt),
                    listened_count: p.listenedCount
                )
            },
            journal_entries: journal.map { e in
                BackupJournalEntry(
                    id: e.id,
                    podcast_id: e.podcastId,
                    podcast_title: e.podcastTitle,
                    podcast_artwork_url: e.podcastArtworkUrl,
                    episode_guid: e.episodeGuid,
                    episode_title: e.episodeTitle,
                    completion_type: e.completionType,
                    is_skipped: e.isSkipped,
                    episode_duration_secs: e.episodeDurationSecs,
                    time_listened_secs: e.timeListenedSecs,
                    rating: e.rating,
                    personal_note: e.personalNote,
                    played_at: SyncManager.formatISO8601(e.playedAt),
                    bookmarks: e.sortedBookmarks.map { bm in
                        BackupBookmark(
                            id: bm.id,
                            timestamp_secs: bm.timestampSecs,
                            label: bm.label,
                            created_at: SyncManager.formatISO8601(bm.createdAt)
                        )
                    }
                )
            },
            episode_progress: progress.map { pr in
                BackupProgress(
                    podcast_id: pr.podcastId,
                    episode_guid: pr.episodeGuid,
                    progress_secs: pr.progressSecs,
                    duration_secs: pr.durationSecs.map(Int.init),
                    updated_at: SyncManager.formatISO8601(pr.updatedAt)
                )
            },
            queue_items: queue.map { q in
                BackupQueueItem(
                    id: q.id,
                    podcast_id: q.podcastId,
                    podcast_title: q.podcastTitle,
                    podcast_artwork_url: q.podcastArtworkUrl,
                    episode_guid: q.episodeGuid,
                    episode_title: q.episodeTitle,
                    enclosure_url: q.enclosureUrl,
                    duration_secs: q.durationSecs,
                    position: q.position,
                    progress_secs: q.progressSecs,
                    added_at: SyncManager.formatISO8601(q.addedAt)
                )
            },
            playlists: playlists.map { pl in
                let eps = (epsByPlaylist[pl.id] ?? []).sorted { $0.position < $1.position }
                return BackupPlaylist(
                    uuid: pl.id,
                    title: pl.title,
                    description: pl.playlistDescription,
                    is_smart: pl.isSmart,
                    smart_rules: pl.smartRules,
                    auto_remove_finished: pl.autoRemoveFinished,
                    last_played_episode_guid: pl.lastPlayedEpisodeGuid,
                    last_played_position_secs: pl.lastPlayedPositionSecs,
                    created_at: SyncManager.formatISO8601(pl.createdAt),
                    updated_at: SyncManager.formatISO8601(pl.updatedAt),
                    episodes: eps.map { pe in
                        BackupPlaylistEpisode(
                            episode_guid: pe.episodeGuid,
                            episode_title: pe.episodeTitle,
                            podcast_id: pe.podcastId,
                            podcast_title: pe.podcastTitle,
                            podcast_artwork_url: pe.podcastArtworkUrl,
                            enclosure_url: pe.enclosureUrl,
                            duration_secs: pe.durationSecs,
                            position: pe.position,
                            is_completed: pe.isCompleted,
                            added_at: SyncManager.formatISO8601(pe.addedAt)
                        )
                    }
                )
            },
            dismissed_episodes: dismissed.map { d in
                BackupDismissed(
                    podcast_id: d.podcastId,
                    episode_guid: d.episodeGuid,
                    dismissed_at: SyncManager.formatISO8601(d.dismissedAt)
                )
            }
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(doc)
    }

    // MARK: - JSON Import (from Docker polar-export.json or Polar backup)

    public static func importJSON(data: Data, modelContext: ModelContext) throws -> ImportSummary {
        let doc = try JSONDecoder().decode(BackupDocument.self, from: data)

        // Map old SQLite podcast ID -> resolved stable local podcast ID
        var idMap: [Int: Int] = [:]
        let existingPods = (try? modelContext.fetch(FetchDescriptor<PodcastItem>())) ?? []
        var podByNormFeed: [String: PodcastItem] = [:]
        for p in existingPods {
            podByNormFeed[PodcastItem.normalizeFeedUrl(p.feedUrl)] = p
        }

        var podCount = 0
        for p in doc.podcasts {
            let norm = PodcastItem.normalizeFeedUrl(p.feed_url)
            let resolvedId: Int
            if let existing = podByNormFeed[norm] {
                resolvedId = existing.id
                existing.title = p.title
                if let art = p.artwork_url { existing.artworkUrl = art }
                if let itunes = p.itunes_id { existing.itunesId = itunes }
                if let web = p.website_url { existing.websiteUrl = web }
                if p.subscribed { existing.isSubscribed = true }
                if let order = p.sync_order { existing.syncOrder = order }
                if let lim = p.sync_limit { existing.syncLimit = lim }
                existing.listenedCount = max(existing.listenedCount, p.listened_count ?? 0)
            } else {
                let stableId = PodcastItem.stableId(forFeedUrl: p.feed_url)
                resolvedId = stableId
                let item = PodcastItem(
                    id: stableId,
                    title: p.title,
                    feedUrl: p.feed_url,
                    artworkUrl: p.artwork_url,
                    itunesId: p.itunes_id,
                    websiteUrl: p.website_url,
                    isSubscribed: p.subscribed,
                    syncOrder: p.sync_order ?? "oldest_first",
                    syncLimit: p.sync_limit ?? 5,
                    syncStartAfterGuid: p.sync_start_after_guid,
                    createdAt: SyncManager.parseServerDate(p.created_at) ?? Date(),
                    listenedCount: p.listened_count ?? 0
                )
                modelContext.insert(item)
                podByNormFeed[norm] = item
                podCount += 1
            }
            idMap[p.id] = resolvedId
        }

        // Journal entries + bookmarks
        let existingJournal = (try? modelContext.fetch(FetchDescriptor<JournalEntryItem>())) ?? []
        var journalByGuid = Dictionary(uniqueKeysWithValues: existingJournal.map { ($0.episodeGuid, $0) })
        var journalCount = 0
        for j in doc.journal_entries where !j.episode_guid.isEmpty {
            let mappedPodId = idMap[j.podcast_id] ?? j.podcast_id
            let isSkip = (j.is_skipped ?? false) || j.completion_type == "skipped"
            let compType = isSkip ? "skipped" : (j.completion_type ?? "finished")
            let playedDate = SyncManager.parseServerDate(j.played_at) ?? Date()

            let targetEntry: JournalEntryItem
            if let existing = journalByGuid[j.episode_guid] {
                existing.completionType = compType
                existing.isSkipped = isSkip
                if existing.rating == nil { existing.rating = j.rating }
                if (existing.personalNote ?? "").isEmpty { existing.personalNote = j.personal_note }
                targetEntry = existing
            } else {
                let item = JournalEntryItem(
                    podcastId: mappedPodId,
                    podcastTitle: j.podcast_title ?? "Podcast",
                    podcastArtworkUrl: j.podcast_artwork_url,
                    episodeGuid: j.episode_guid,
                    episodeTitle: j.episode_title ?? "Episode",
                    completionType: compType,
                    episodeDurationSecs: j.episode_duration_secs,
                    timeListenedSecs: j.time_listened_secs,
                    rating: j.rating,
                    personalNote: j.personal_note,
                    playedAt: playedDate,
                    isSkipped: isSkip,
                    isSynced: true
                )
                modelContext.insert(item)
                journalByGuid[j.episode_guid] = item
                targetEntry = item
                journalCount += 1
            }

            let existingBmKeys = Set(targetEntry.sortedBookmarks.map { "\($0.timestampSecs)|\($0.label)" })
            for bm in j.bookmarks ?? [] {
                let key = "\(bm.timestamp_secs)|\(bm.label)"
                if !existingBmKeys.contains(key) {
                    let item = ChapterBookmarkItem(
                        journalEntryId: targetEntry.id,
                        timestampSecs: bm.timestamp_secs,
                        label: bm.label,
                        createdAt: SyncManager.parseServerDate(bm.created_at) ?? Date()
                    )
                    modelContext.insert(item)
                    targetEntry.appendBookmark(item)
                }
            }
        }

        // Episode progress
        let existingProgress = (try? modelContext.fetch(FetchDescriptor<EpisodeProgressItem>())) ?? []
        var progressByGuid = Dictionary(uniqueKeysWithValues: existingProgress.map { ($0.episodeGuid, $0) })
        var progressCount = 0
        for pr in doc.episode_progress where !pr.episode_guid.isEmpty && pr.progress_secs > 0 {
            let mappedPodId = idMap[pr.podcast_id] ?? pr.podcast_id
            let updated = SyncManager.parseServerDate(pr.updated_at) ?? Date()
            if let existing = progressByGuid[pr.episode_guid] {
                if updated > existing.updatedAt {
                    existing.progressSecs = pr.progress_secs
                    existing.durationSecs = pr.duration_secs.map(Double.init) ?? existing.durationSecs
                    existing.updatedAt = updated
                }
            } else {
                let item = EpisodeProgressItem(
                    podcastId: mappedPodId,
                    episodeGuid: pr.episode_guid,
                    progressSecs: pr.progress_secs,
                    durationSecs: pr.duration_secs.map(Double.init),
                    updatedAt: updated
                )
                modelContext.insert(item)
                progressByGuid[pr.episode_guid] = item
                progressCount += 1
            }
            AudioManager.shared.saveSavedProgress(
                for: pr.episode_guid,
                time: pr.progress_secs,
                podcastId: mappedPodId,
                durationSecs: pr.duration_secs.map(Double.init),
                updatedAt: updated,
                isSynced: true
            )
        }

        // Queue items
        let existingQueue = (try? modelContext.fetch(FetchDescriptor<QueueEpisodeItem>())) ?? []
        var queueGuids = Set(existingQueue.map(\.episodeGuid))
        var queueCount = 0
        for q in doc.queue_items where !q.episode_guid.isEmpty && !queueGuids.contains(q.episode_guid) {
            let mappedPodId = idMap[q.podcast_id] ?? q.podcast_id
            let item = QueueEpisodeItem(
                podcastId: mappedPodId,
                podcastTitle: q.podcast_title ?? "Podcast",
                podcastArtworkUrl: q.podcast_artwork_url,
                episodeGuid: q.episode_guid,
                episodeTitle: q.episode_title,
                enclosureUrl: q.enclosure_url,
                durationSecs: q.duration_secs,
                position: q.position,
                progressSecs: q.progress_secs ?? 0,
                addedAt: SyncManager.parseServerDate(q.added_at) ?? Date()
            )
            modelContext.insert(item)
            queueGuids.insert(q.episode_guid)
            queueCount += 1
        }

        // Playlists & Playlist Episodes
        let existingPlaylists = (try? modelContext.fetch(FetchDescriptor<PlaylistItem>())) ?? []
        var playlistIds = Set(existingPlaylists.map(\.id))
        let existingPlEps = (try? modelContext.fetch(FetchDescriptor<PlaylistEpisodeItem>())) ?? []
        var plEpKeys = Set(existingPlEps.map { "\($0.playlistId)_\($0.episodeGuid)" })
        var playlistCount = 0
        for pl in doc.playlists {
            if !playlistIds.contains(pl.uuid) {
                let item = PlaylistItem(
                    id: pl.uuid,
                    title: pl.title,
                    playlistDescription: pl.description,
                    isSmart: pl.is_smart ?? false,
                    smartRules: pl.smart_rules,
                    autoRemoveFinished: pl.auto_remove_finished ?? false,
                    createdAt: SyncManager.parseServerDate(pl.created_at) ?? Date(),
                    updatedAt: SyncManager.parseServerDate(pl.updated_at) ?? Date(),
                    episodeGuids: (pl.episodes ?? []).map(\.episode_guid),
                    lastPlayedEpisodeGuid: pl.last_played_episode_guid,
                    lastPlayedPositionSecs: pl.last_played_position_secs
                )
                modelContext.insert(item)
                playlistIds.insert(pl.uuid)
                playlistCount += 1
            }

            for pe in pl.episodes ?? [] {
                let key = "\(pl.uuid)_\(pe.episode_guid)"
                guard !plEpKeys.contains(key) else { continue }
                let mappedPodId = pe.podcast_id.map { idMap[$0] ?? $0 }
                let epItem = PlaylistEpisodeItem(
                    id: key,
                    playlistId: pl.uuid,
                    episodeGuid: pe.episode_guid,
                    episodeTitle: pe.episode_title,
                    podcastId: mappedPodId,
                    podcastTitle: pe.podcast_title,
                    podcastArtworkUrl: pe.podcast_artwork_url,
                    enclosureUrl: pe.enclosure_url,
                    durationSecs: pe.duration_secs,
                    position: pe.position,
                    isCompleted: pe.is_completed ?? false,
                    addedAt: SyncManager.parseServerDate(pe.added_at) ?? Date()
                )
                modelContext.insert(epItem)
                plEpKeys.insert(key)
            }
        }

        // Dismissed inbox items
        let existingDismissed = (try? modelContext.fetch(FetchDescriptor<DismissedEpisodeItem>())) ?? []
        var dismissedGuids = Set(existingDismissed.map(\.episodeGuid))
        var dismissedCount = 0
        for d in doc.dismissed_episodes where !d.episode_guid.isEmpty && !dismissedGuids.contains(d.episode_guid) {
            let mappedPodId = idMap[d.podcast_id] ?? d.podcast_id
            let item = DismissedEpisodeItem(
                podcastId: mappedPodId,
                episodeGuid: d.episode_guid,
                dismissedAt: SyncManager.parseServerDate(d.dismissed_at) ?? Date()
            )
            modelContext.insert(item)
            dismissedGuids.insert(d.episode_guid)
            dismissedCount += 1
        }

        try modelContext.save()
        CloudKitDeduplicator.deduplicateAll(in: modelContext)

        return ImportSummary(
            podcasts: podCount,
            journalEntries: journalCount,
            progressItems: progressCount,
            queueItems: queueCount,
            playlists: playlistCount,
            dismissedItems: dismissedCount
        )
    }

    // MARK: - OPML 2.0 Export & Import

    public static func exportOPML(modelContext: ModelContext) -> Data {
        let podcasts = ((try? modelContext.fetch(FetchDescriptor<PodcastItem>())) ?? [])
            .filter(\.isSubscribed)
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>Polar Subscriptions</title>
            <dateCreated>\(SyncManager.formatISO8601(Date()))</dateCreated>
          </head>
          <body>
        """
        for pod in podcasts {
            let escTitle = escapeXML(pod.title)
            let escUrl = escapeXML(pod.feedUrl)
            xml += "\n    <outline type=\"rss\" text=\"\(escTitle)\" title=\"\(escTitle)\" xmlUrl=\"\(escUrl)\" />"
        }
        xml += "\n  </body>\n</opml>\n"
        return Data(xml.utf8)
    }

    public static func importOPML(data: Data, modelContext: ModelContext) -> Int {
        let outlines = OPMLParserDelegate.parse(data: data)
        let existingPods = (try? modelContext.fetch(FetchDescriptor<PodcastItem>())) ?? []
        var existingByFeed = Dictionary(uniqueKeysWithValues: existingPods.map { (PodcastItem.normalizeFeedUrl($0.feedUrl), $0) })

        var added = 0
        for (title, feedUrl) in outlines {
            let norm = PodcastItem.normalizeFeedUrl(feedUrl)
            guard !norm.isEmpty else { continue }
            if let existing = existingByFeed[norm] {
                if !existing.isSubscribed {
                    existing.isSubscribed = true
                    added += 1
                }
            } else {
                let pod = PodcastItem(
                    title: title.isEmpty ? "Podcast" : title,
                    feedUrl: feedUrl,
                    isSubscribed: true,
                    syncOrder: "newest_first"
                )
                modelContext.insert(pod)
                existingByFeed[norm] = pod
                added += 1
            }
        }
        try? modelContext.save()
        return added
    }

    private static func escapeXML(_ str: String) -> String {
        str
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

private final class OPMLParserDelegate: NSObject, XMLParserDelegate {
    private var items: [(String, String)] = []

    static func parse(data: Data) -> [(String, String)] {
        let delegate = OPMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.items
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        guard elementName.lowercased() == "outline" else { return }
        let xmlUrl = attributeDict["xmlUrl"] ?? attributeDict["xmlurl"] ?? ""
        guard !xmlUrl.isEmpty else { return }
        let title = attributeDict["title"] ?? attributeDict["text"] ?? "Podcast"
        items.append((title, xmlUrl))
    }
}
