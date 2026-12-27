import Foundation
import SwiftData

/// CloudKit-synced episode resume progress record.
/// Replaces server-side `EpisodeProgress` so in-progress timestamps sync automatically across iPhone, iPad, and Mac.
@Model
public final class EpisodeProgressItem {
    public var podcastId: Int = 0
    public var episodeGuid: String = ""
    public var progressSecs: Double = 0
    public var durationSecs: Double?
    public var updatedAt: Date = Date()

    public init(
        podcastId: Int,
        episodeGuid: String,
        progressSecs: Double,
        durationSecs: Double? = nil,
        updatedAt: Date = Date()
    ) {
        self.podcastId = podcastId
        self.episodeGuid = episodeGuid
        self.progressSecs = progressSecs
        self.durationSecs = durationSecs
        self.updatedAt = updatedAt
    }
}
