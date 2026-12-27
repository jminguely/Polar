import Foundation
import SwiftData

@Model
public final class PodcastItem {
    public var id: Int = 0
    public var title: String = ""
    public var feedUrl: String = ""
    public var artworkUrl: String?
    public var itunesId: String?
    public var websiteUrl: String?
    public var author: String?
    public var podcastDescription: String?
    public var isSubscribed: Bool = true
    public var syncOrder: String = "oldest_first"
    public var syncLimit: Int = 5
    public var syncStartAfterGuid: String?
    public var createdAt: Date = Date()
    public var listenedCount: Int = 0
    public var feedETag: String?
    public var feedLastModified: String?

    public init(
        id: Int? = nil,
        title: String,
        feedUrl: String,
        artworkUrl: String? = nil,
        itunesId: String? = nil,
        websiteUrl: String? = nil,
        author: String? = nil,
        podcastDescription: String? = nil,
        isSubscribed: Bool = true,
        syncOrder: String = "oldest_first",
        syncLimit: Int = 5,
        syncStartAfterGuid: String? = nil,
        createdAt: Date = Date(),
        listenedCount: Int = 0,
        feedETag: String? = nil,
        feedLastModified: String? = nil
    ) {
        self.id = id ?? Self.stableId(forFeedUrl: feedUrl)
        self.title = title
        self.feedUrl = feedUrl
        self.artworkUrl = artworkUrl
        self.itunesId = itunesId
        self.websiteUrl = websiteUrl
        self.author = author
        self.podcastDescription = podcastDescription
        self.isSubscribed = isSubscribed
        self.syncOrder = syncOrder
        self.syncLimit = syncLimit
        self.syncStartAfterGuid = syncStartAfterGuid
        self.createdAt = createdAt
        self.listenedCount = listenedCount
        self.feedETag = feedETag
        self.feedLastModified = feedLastModified
    }

    public static func normalizeFeedUrl(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
    }

    /// Deterministic positive 31-bit FNV-1a ID from normalized feed URL so independent
    /// devices subscribing to the same RSS feed converge on the exact same `podcastId`.
    public static func stableId(forFeedUrl feedUrl: String) -> Int {
        let norm = normalizeFeedUrl(feedUrl)
        var hash: UInt64 = 14695981039346656037
        for byte in norm.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        let positive = Int(hash & 0x3FFF_FFFF)
        return max(10_000, positive)
    }
}
