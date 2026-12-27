import Foundation
import SwiftData

@Model
public final class ChapterBookmarkItem {
    public var id: Int = 0
    public var journalEntryId: Int = 0
    public var timestampSecs: Int = 0
    public var label: String = ""
    public var createdAt: Date = Date()

    public var journalEntry: JournalEntryItem?

    public init(
        id: Int? = nil,
        journalEntryId: Int,
        timestampSecs: Int,
        label: String,
        createdAt: Date = Date()
    ) {
        self.id = id ?? PodcastItem.stableId(forFeedUrl: "bm|\(journalEntryId)|\(timestampSecs)|\(UUID().uuidString)")
        self.journalEntryId = journalEntryId
        self.timestampSecs = timestampSecs
        self.label = label
        self.createdAt = createdAt
    }
}
