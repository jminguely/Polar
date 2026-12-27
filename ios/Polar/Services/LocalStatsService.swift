import Foundation
import SwiftData

/// Computes listening insights directly from local SwiftData records (< 5ms, 100% offline-first).
@MainActor
public enum LocalStatsService {
    public static func overview(
        journalEntries: [JournalEntryItem],
        podcasts: [PodcastItem]
    ) -> APIStatsOverview {
        var listened = 0
        var skipped = 0
        var abandoned = 0
        var totalSecs: Double = 0
        var earliestDate: Date?
        var trackedPodIds = Set(podcasts.filter(\.isSubscribed).map(\.id))

        for entry in journalEntries {
            trackedPodIds.insert(entry.podcastId)
            let isSkip = entry.isSkipped || entry.completionType == "skipped"
            if isSkip {
                skipped += 1
            } else if entry.completionType == "abandoned" {
                abandoned += 1
                totalSecs += Double(entry.timeListenedSecs ?? 0)
            } else {
                listened += 1
                let secs = entry.timeListenedSecs ?? entry.episodeDurationSecs ?? 0
                totalSecs += Double(max(0, secs))
            }

            if entry.playedAt > Date(timeIntervalSince1970: 946_684_800) { // > 2000-01-01
                if let current = earliestDate {
                    if entry.playedAt < current { earliestDate = entry.playedAt }
                } else {
                    earliestDate = entry.playedAt
                }
            }
        }

        return APIStatsOverview(
            total_episodes_listened: listened,
            total_episodes_skipped: skipped,
            total_episodes_abandoned: abandoned,
            total_hours_listened: ((totalSecs / 3600.0) * 10.0).rounded() / 10.0,
            total_podcasts_tracked: trackedPodIds.count,
            first_listen_date: earliestDate.map { SyncManager.formatISO8601($0) }
        )
    }

    public static func topPodcasts(
        period: String,
        limit: Int = 10,
        journalEntries: [JournalEntryItem],
        podcasts: [PodcastItem]
    ) -> [APITopPodcast] {
        let now = Date()
        let cutoff: Date?
        switch period {
        case "month":
            cutoff = Calendar.current.date(byAdding: .day, value: -30, to: now)
        case "year":
            cutoff = Calendar.current.date(byAdding: .day, value: -365, to: now)
        default:
            cutoff = nil
        }

        let podsById = Dictionary(uniqueKeysWithValues: podcasts.map { ($0.id, $0) })
        var countMap: [Int: Int] = [:]
        var secsMap: [Int: Double] = [:]
        var titleFallback: [Int: String] = [:]
        var artFallback: [Int: String] = [:]

        for entry in journalEntries {
            let isSkip = entry.isSkipped || entry.completionType == "skipped"
            guard !isSkip else { continue }
            if let cutoff, entry.playedAt < cutoff { continue }

            countMap[entry.podcastId, default: 0] += 1
            let secs = entry.timeListenedSecs ?? entry.episodeDurationSecs ?? 0
            secsMap[entry.podcastId, default: 0] += Double(max(0, secs))
            if titleFallback[entry.podcastId] == nil {
                titleFallback[entry.podcastId] = entry.podcastTitle
            }
            if artFallback[entry.podcastId] == nil, let art = entry.podcastArtworkUrl {
                artFallback[entry.podcastId] = art
            }
        }

        let results: [APITopPodcast] = countMap.map { pid, count in
            let pod = podsById[pid]
            let hours = (((secsMap[pid] ?? 0) / 3600.0) * 10.0).rounded() / 10.0
            return APITopPodcast(
                podcast_id: pid,
                title: pod?.title ?? titleFallback[pid] ?? "Podcast",
                artwork_url: pod?.artworkUrl ?? artFallback[pid],
                listened_count: count,
                hours_listened: hours
            )
        }

        return Array(
            results
                .sorted { lhs, rhs in
                    if lhs.hours_listened != rhs.hours_listened {
                        return lhs.hours_listened > rhs.hours_listened
                    }
                    return lhs.listened_count > rhs.listened_count
                }
                .prefix(limit)
        )
    }

    public static func completionRates(
        journalEntries: [JournalEntryItem],
        podcasts: [PodcastItem]
    ) -> [APICompletionRate] {
        let subscribed = podcasts.filter(\.isSubscribed)
        var listenedByPod: [Int: Set<String>] = [:]
        for entry in journalEntries {
            let isSkip = entry.isSkipped || entry.completionType == "skipped"
            if !isSkip {
                listenedByPod[entry.podcastId, default: []].insert(entry.episodeGuid)
            }
        }

        var rows: [APICompletionRate] = []
        for pod in subscribed {
            let listenedCount = max(listenedByPod[pod.id]?.count ?? 0, pod.listenedCount)
            let cachedEps = EpisodeCacheManager.shared.getCachedEpisodes(for: pod.id, allowDiskRead: false) ?? []
            let totalFeed = max(cachedEps.count, listenedCount)
            guard totalFeed > 0 else { continue }
            let pct = min(100.0, ((Double(listenedCount) / Double(totalFeed)) * 1000.0).rounded() / 10.0)
            rows.append(
                APICompletionRate(
                    podcast_id: pod.id,
                    title: pod.title,
                    artwork_url: pod.artworkUrl,
                    total_feed_episodes: totalFeed,
                    listened_episodes: listenedCount,
                    completion_rate_pct: pct
                )
            )
        }

        return rows.sorted { $0.completion_rate_pct > $1.completion_rate_pct }
    }
}
