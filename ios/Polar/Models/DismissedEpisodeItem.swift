import Foundation
import SwiftData

/// CloudKit-synced record of dismissed/skipped inbox episodes.
/// Ensures dismissing an episode on iPhone keeps it hidden on Mac without relying on a central backend.
@Model
public final class DismissedEpisodeItem {
    public var podcastId: Int = 0
    public var episodeGuid: String = ""
    public var dismissedAt: Date = Date()

    public init(
        podcastId: Int,
        episodeGuid: String,
        dismissedAt: Date = Date()
    ) {
        self.podcastId = podcastId
        self.episodeGuid = episodeGuid
        self.dismissedAt = dismissedAt
    }
}
