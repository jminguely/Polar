import Foundation
import SwiftData

/// Deterministic deduplicator for CloudKit-synced SwiftData records.
/// Because SwiftData + CloudKit disallows `@Attribute(.unique)`, concurrent edits across
/// iPhone, iPad, and Mac can occasionally create duplicate rows. Running this lightweight
/// merge pass on launch and after remote iCloud updates keeps the store spotless.
@MainActor
public enum CloudKitDeduplicator {
    public static func deduplicateAll(in context: ModelContext) {
        var didChange = false
        didChange = deduplicatePodcasts(in: context) || didChange
        didChange = deduplicateJournal(in: context) || didChange
        didChange = deduplicateProgress(in: context) || didChange
        didChange = deduplicateDismissed(in: context) || didChange
        didChange = deduplicateQueue(in: context) || didChange
        didChange = deduplicatePlaylists(in: context) || didChange
        didChange = deduplicatePlaylistEpisodes(in: context) || didChange
        didChange = deduplicateInbox(in: context) || didChange

        if didChange {
            try? context.save()
        }
    }

    private static func deduplicatePodcasts(in context: ModelContext) -> Bool {
        guard let all = try? context.fetch(FetchDescriptor<PodcastItem>()), all.count > 1 else { return false }
        var byKey: [String: [PodcastItem]] = [:]
        for p in all {
            let key = PodcastItem.normalizeFeedUrl(p.feedUrl)
            guard !key.isEmpty else { continue }
            byKey[key, default: []].append(p)
        }

        var changed = false
        for (_, group) in byKey where group.count > 1 {
            let sorted = group.sorted { a, b in
                if a.isSubscribed != b.isSubscribed { return a.isSubscribed }
                if a.listenedCount != b.listenedCount { return a.listenedCount > b.listenedCount }
                return a.createdAt < b.createdAt
            }
            guard let winner = sorted.first else { continue }
            for dup in sorted.dropFirst() {
                winner.listenedCount = max(winner.listenedCount, dup.listenedCount)
                if winner.artworkUrl == nil { winner.artworkUrl = dup.artworkUrl }
                if winner.itunesId == nil { winner.itunesId = dup.itunesId }
                if winner.websiteUrl == nil { winner.websiteUrl = dup.websiteUrl }
                if winner.author == nil { winner.author = dup.author }
                if winner.podcastDescription == nil { winner.podcastDescription = dup.podcastDescription }
                context.delete(dup)
                changed = true
            }
        }
        return changed
    }

    private static func deduplicateJournal(in context: ModelContext) -> Bool {
        guard let all = try? context.fetch(FetchDescriptor<JournalEntryItem>()), all.count > 1 else { return false }
        var byGuid: [String: [JournalEntryItem]] = [:]
        for e in all where !e.episodeGuid.isEmpty {
            byGuid[e.episodeGuid, default: []].append(e)
        }

        var changed = false
        for (_, group) in byGuid where group.count > 1 {
            let sorted = group.sorted { a, b in
                let aRich = (a.personalNote?.isEmpty == false ? 2 : 0) + (a.rating != nil ? 1 : 0)
                let bRich = (b.personalNote?.isEmpty == false ? 2 : 0) + (b.rating != nil ? 1 : 0)
                if aRich != bRich { return aRich > bRich }
                return a.playedAt > b.playedAt
            }
            guard let winner = sorted.first else { continue }
            for dup in sorted.dropFirst() {
                if winner.rating == nil { winner.rating = dup.rating }
                if winner.personalNote == nil || winner.personalNote?.isEmpty == true {
                    winner.personalNote = dup.personalNote
                }
                for bm in dup.bookmarks ?? [] {
                    winner.appendBookmark(bm)
                }
                context.delete(dup)
                changed = true
            }
        }
        return changed
    }

    private static func deduplicateProgress(in context: ModelContext) -> Bool {
        guard let all = try? context.fetch(FetchDescriptor<EpisodeProgressItem>()), all.count > 1 else { return false }
        var byGuid: [String: [EpisodeProgressItem]] = [:]
        for item in all where !item.episodeGuid.isEmpty {
            byGuid[item.episodeGuid, default: []].append(item)
        }

        var changed = false
        for (_, group) in byGuid where group.count > 1 {
            let sorted = group.sorted { $0.updatedAt > $1.updatedAt }
            for dup in sorted.dropFirst() {
                context.delete(dup)
                changed = true
            }
        }
        return changed
    }

    private static func deduplicateDismissed(in context: ModelContext) -> Bool {
        guard let all = try? context.fetch(FetchDescriptor<DismissedEpisodeItem>()), all.count > 1 else { return false }
        var seen = Set<String>()
        var changed = false
        for item in all {
            if seen.contains(item.episodeGuid) {
                context.delete(item)
                changed = true
            } else {
                seen.insert(item.episodeGuid)
            }
        }
        return changed
    }

    private static func deduplicateQueue(in context: ModelContext) -> Bool {
        guard let all = try? context.fetch(FetchDescriptor<QueueEpisodeItem>()), all.count > 1 else { return false }
        var byGuid: [String: [QueueEpisodeItem]] = [:]
        for item in all where !item.episodeGuid.isEmpty {
            byGuid[item.episodeGuid, default: []].append(item)
        }

        var changed = false
        for (_, group) in byGuid where group.count > 1 {
            let sorted = group.sorted { a, b in
                if a.position != b.position { return a.position < b.position }
                return a.addedAt < b.addedAt
            }
            guard let winner = sorted.first else { continue }
            for dup in sorted.dropFirst() {
                winner.progressSecs = max(winner.progressSecs, dup.progressSecs)
                context.delete(dup)
                changed = true
            }
        }
        return changed
    }

    private static func deduplicatePlaylists(in context: ModelContext) -> Bool {
        guard let all = try? context.fetch(FetchDescriptor<PlaylistItem>()), all.count > 1 else { return false }
        var byId: [String: [PlaylistItem]] = [:]
        for pl in all where !pl.id.isEmpty {
            byId[pl.id, default: []].append(pl)
        }

        var changed = false
        for (_, group) in byId where group.count > 1 {
            let sorted = group.sorted { $0.updatedAt > $1.updatedAt }
            for dup in sorted.dropFirst() {
                context.delete(dup)
                changed = true
            }
        }
        return changed
    }

    private static func deduplicatePlaylistEpisodes(in context: ModelContext) -> Bool {
        guard let all = try? context.fetch(FetchDescriptor<PlaylistEpisodeItem>()), all.count > 1 else { return false }
        var byKey: [String: [PlaylistEpisodeItem]] = [:]
        for ep in all {
            let key = "\(ep.playlistId)_\(ep.episodeGuid)"
            byKey[key, default: []].append(ep)
        }

        var changed = false
        for (_, group) in byKey where group.count > 1 {
            let sorted = group.sorted { $0.position < $1.position }
            for dup in sorted.dropFirst() {
                context.delete(dup)
                changed = true
            }
        }
        return changed
    }

    private static func deduplicateInbox(in context: ModelContext) -> Bool {
        guard let all = try? context.fetch(FetchDescriptor<NewEpisodeItem>()), all.count > 1 else { return false }
        var byGuid: [String: [NewEpisodeItem]] = [:]
        for item in all where !item.episodeGuid.isEmpty {
            byGuid[item.episodeGuid, default: []].append(item)
        }

        var changed = false
        for (_, group) in byGuid where group.count > 1 {
            let sorted = group.sorted { a, b in
                if a.isDismissed != b.isDismissed { return a.isDismissed }
                return a.discoveredAt > b.discoveredAt
            }
            guard let winner = sorted.first else { continue }
            for dup in sorted.dropFirst() {
                if dup.isDismissed { winner.isDismissed = true }
                if dup.isQueued { winner.isQueued = true }
                context.delete(dup)
                changed = true
            }
        }
        return changed
    }
}
