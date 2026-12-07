import Foundation

public struct PodcastFlowResult {
    public let continueListening: [APIEpisode]
    public let upNext: [APIEpisode]

    public var isEmpty: Bool {
        continueListening.isEmpty && upNext.isEmpty
    }
}

public enum FlowHelper {
    /// Compute the Flow view for a podcast:
    /// - `continueListening`: in-progress episodes (> 10s, not finished/skipped), ordered by most recently played first.
    /// - `upNext`: unplayed episodes AFTER the top resumable episode in the chosen asc/desc order,
    ///   falling back to all unplayed episodes in asc/desc order if nothing is in progress or nothing follows it.
    public static func computeFlow(
        episodes: [APIEpisode],
        syncOrder: String,
        finishedGuids: Set<String>,
        progressMap: [String: SavedEpisodeProgress],
        currentEpisodeGuid: String? = nil,
        currentEpisodeTime: Double = 0
    ) -> PodcastFlowResult {
        // RSS feeds arrive newest-first; oldest_first (asc) reverses the list
        let ordered: [APIEpisode] = (syncOrder == "oldest_first") ? Array(episodes.reversed()) : episodes

        func isDone(_ ep: APIEpisode) -> Bool {
            ep.played || ep.skipped || finishedGuids.contains(ep.guid)
        }

        func progressSeconds(for ep: APIEpisode) -> Double {
            if currentEpisodeGuid == ep.guid, currentEpisodeTime > 0 {
                return currentEpisodeTime
            }
            if let local = progressMap[ep.guid]?.progressSecs, local > 0 {
                return local
            }
            return Double(ep.progressSecs)
        }

        func lastPlayedDate(for ep: APIEpisode) -> Date {
            if currentEpisodeGuid == ep.guid {
                return Date.distantFuture
            }
            if let localDate = progressMap[ep.guid]?.updatedAt {
                return localDate
            }
            if let serverDate = SyncManager.parseServerDate(ep.progress_updated_at) {
                return serverDate
            }
            return Date.distantPast
        }

        // 1. In-progress episodes (currently active episode immediately, plus >10s progress, most recently played first)
        let continueListening = ordered
            .filter { !isDone($0) && (currentEpisodeGuid == $0.guid || progressSeconds(for: $0) > 10) }
            .sorted { lastPlayedDate(for: $0) > lastPlayedDate(for: $1) }

        let continueGuids = Set(continueListening.map(\.guid))

        // 2. Remaining unplayed episodes in chosen asc/desc order
        let allUnplayed = ordered.filter { !isDone($0) && !continueGuids.contains($0.guid) }

        // 3. If there's a top resumable episode, anchor Up Next after it; fallback to allUnplayed if nothing follows
        let upNext: [APIEpisode]
        if let anchor = continueListening.first,
           let anchorIdx = ordered.firstIndex(where: { $0.guid == anchor.guid }) {
            let suffix = ordered.suffix(from: ordered.index(after: anchorIdx))
                .filter { !isDone($0) && !continueGuids.contains($0.guid) }
            upNext = suffix.isEmpty ? allUnplayed : Array(suffix)
        } else {
            upNext = allUnplayed
        }

        return PodcastFlowResult(continueListening: continueListening, upNext: upNext)
    }

    /// Determine the next episode to auto-play when finishing an episode in `.podcastFlow(podcastId)`.
    public static func nextEpisodeAfter(
        finishedGuid: String,
        episodes: [APIEpisode],
        syncOrder: String,
        finishedGuids: Set<String>,
        progressMap: [String: SavedEpisodeProgress]
    ) -> APIEpisode? {
        var updatedFinished = finishedGuids
        updatedFinished.insert(finishedGuid)

        let ordered: [APIEpisode] = (syncOrder == "oldest_first") ? Array(episodes.reversed()) : episodes
        if let finishedIdx = ordered.firstIndex(where: { $0.guid == finishedGuid }) {
            let after = ordered.suffix(from: ordered.index(after: finishedIdx))
            if let next = after.first(where: { !$0.played && !$0.skipped && !updatedFinished.contains($0.guid) }) {
                return next
            }
        }

        let flow = computeFlow(
            episodes: episodes,
            syncOrder: syncOrder,
            finishedGuids: updatedFinished,
            progressMap: progressMap
        )
        return flow.continueListening.first ?? flow.upNext.first
    }
}
