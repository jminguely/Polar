import Foundation
import SwiftData

@Model
public final class NewEpisodeItem {
    public var id: Int = 0
    public var podcastId: Int = 0
    public var podcastTitle: String = ""
    public var podcastArtworkUrl: String?
    public var episodeGuid: String = ""
    public var title: String = ""
    public var episodeDescription: String?
    public var enclosureUrl: String?
    public var durationSecs: Int?
    public var pubDate: Date?
    public var isDismissed: Bool = false
    public var isQueued: Bool = false
    public var discoveredAt: Date = Date()

    public init(
        id: Int? = nil,
        podcastId: Int,
        podcastTitle: String,
        podcastArtworkUrl: String? = nil,
        episodeGuid: String,
        title: String,
        episodeDescription: String? = nil,
        enclosureUrl: String? = nil,
        durationSecs: Int? = nil,
        pubDate: Date? = nil,
        isDismissed: Bool = false,
        isQueued: Bool = false,
        discoveredAt: Date = Date()
    ) {
        self.id = id ?? PodcastItem.stableId(forFeedUrl: "inbox|\(podcastId)|\(episodeGuid)")
        self.podcastId = podcastId
        self.podcastTitle = podcastTitle
        self.podcastArtworkUrl = podcastArtworkUrl
        self.episodeGuid = episodeGuid
        self.title = title
        self.episodeDescription = episodeDescription
        self.enclosureUrl = enclosureUrl
        self.durationSecs = durationSecs
        self.pubDate = pubDate
        self.isDismissed = isDismissed
        self.isQueued = isQueued
        self.discoveredAt = discoveredAt
    }
}
