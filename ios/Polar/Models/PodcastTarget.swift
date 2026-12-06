import Foundation

/// Unified descriptor for opening PodcastDetailView for either a subscribed or unsubscribed podcast.
public struct PodcastTarget: Identifiable, Hashable {
    public var id: String {
        if let pid = podcastId, pid > 0 {
            return "id_\(pid)"
        }
        return "feed_\(feedUrl ?? title)"
    }

    public let podcastId: Int?
    public let feedUrl: String?
    public let title: String
    public let artworkUrl: String?
    public let author: String?
    public let podcastDescription: String?
    public let isSubscribedHint: Bool
    public let syncOrderHint: String

    public init(
        podcastId: Int? = nil,
        feedUrl: String? = nil,
        title: String,
        artworkUrl: String? = nil,
        author: String? = nil,
        podcastDescription: String? = nil,
        isSubscribedHint: Bool = false,
        syncOrderHint: String = "newest_first"
    ) {
        self.podcastId = podcastId
        self.feedUrl = feedUrl
        self.title = title
        self.artworkUrl = artworkUrl
        self.author = author
        self.podcastDescription = podcastDescription
        self.isSubscribedHint = isSubscribedHint
        self.syncOrderHint = syncOrderHint
    }

    public init(podcast: PodcastItem) {
        self.podcastId = podcast.id
        self.feedUrl = podcast.feedUrl
        self.title = podcast.title
        self.artworkUrl = podcast.artworkUrl
        self.author = nil
        self.podcastDescription = nil
        self.isSubscribedHint = podcast.isSubscribed
        self.syncOrderHint = podcast.syncOrder
    }

    public init(searchResult: APISearchResult) {
        self.podcastId = nil
        self.feedUrl = searchResult.feed_url
        self.title = searchResult.title ?? "Podcast"
        self.artworkUrl = searchResult.artwork_url
        self.author = searchResult.author
        self.podcastDescription = searchResult.description
        self.isSubscribedHint = searchResult.subscribed
        self.syncOrderHint = "newest_first"
    }
}
