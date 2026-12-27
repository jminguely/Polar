import Foundation
import SwiftData

@Model
public final class JournalEntryItem {
    public var id: Int = 0
    public var podcastId: Int = 0
    public var podcastTitle: String = ""
    public var podcastArtworkUrl: String?
    public var episodeGuid: String = ""
    public var episodeTitle: String = ""
    public var completionType: String = "finished"  // "finished", "skipped", "abandoned"
    public var episodeDurationSecs: Int?
    public var timeListenedSecs: Int?
    public var rating: Int?                         // 1-5
    public var personalNote: String?
    public var playedAt: Date = Date()
    public var isSkipped: Bool = false
    public var isSynced: Bool = true

    @Relationship(deleteRule: .cascade, inverse: \ChapterBookmarkItem.journalEntry)
    public var bookmarks: [ChapterBookmarkItem]? = []

    public var sortedBookmarks: [ChapterBookmarkItem] {
        (bookmarks ?? []).sorted(by: { $0.timestampSecs < $1.timestampSecs })
    }

    public func appendBookmark(_ bookmark: ChapterBookmarkItem) {
        bookmark.journalEntry = self
        if bookmarks == nil {
            bookmarks = [bookmark]
        } else {
            bookmarks?.append(bookmark)
        }
    }

    public init(
        id: Int? = nil,
        podcastId: Int,
        podcastTitle: String,
        podcastArtworkUrl: String? = nil,
        episodeGuid: String,
        episodeTitle: String,
        completionType: String = "finished",
        episodeDurationSecs: Int? = nil,
        timeListenedSecs: Int? = nil,
        rating: Int? = nil,
        personalNote: String? = nil,
        playedAt: Date = Date(),
        isSkipped: Bool = false,
        isSynced: Bool = true
    ) {
        self.id = id ?? PodcastItem.stableId(forFeedUrl: "journal|\(podcastId)|\(episodeGuid)")
        self.podcastId = podcastId
        self.podcastTitle = podcastTitle
        self.podcastArtworkUrl = podcastArtworkUrl
        self.episodeGuid = episodeGuid
        self.episodeTitle = episodeTitle
        self.completionType = completionType
        self.episodeDurationSecs = episodeDurationSecs
        self.timeListenedSecs = timeListenedSecs
        self.rating = rating
        self.personalNote = personalNote
        self.playedAt = playedAt
        self.isSkipped = isSkipped
        self.isSynced = isSynced
        self.bookmarks = []
    }
}
