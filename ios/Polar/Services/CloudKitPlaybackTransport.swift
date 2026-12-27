import Foundation
import CloudKit

/// Direct CloudKit Private Database transport for cross-device Active Playback Sessions.
/// Stores a single lightweight `ActivePlaybackSession` CKRecord ("primary") and registers
/// a `CKDatabaseSubscription` silent push so devices stay in sync even away from local Wi-Fi.
/// Lazily accesses `CKContainer` ONLY when iCloud is available and entitled (`ubiquityIdentityToken != nil`),
/// preventing crashes in unsigned/simulator/QA builds.
public final class CloudKitPlaybackTransport {
    private static let recordType = "ActivePlaybackSession"
    private static let recordName = "primary"
    private static let subscriptionID = "polar-active-playback-push"

    private let containerIdentifier: String
    private var cachedDatabase: CKDatabase?
    private var subscriptionRegistered = false

    public init(containerIdentifier: String = PolarApp.cloudKitContainerIdentifier) {
        self.containerIdentifier = containerIdentifier
    }

    private func resolveDatabase() -> CKDatabase? {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return nil
        }
        #endif
        guard FileManager.default.ubiquityIdentityToken != nil else {
            return nil
        }
        if let existing = cachedDatabase {
            return existing
        }
        let db = CKContainer(identifier: containerIdentifier).privateCloudDatabase
        cachedDatabase = db
        return db
    }

    public func ensurePushSubscription() async {
        guard !subscriptionRegistered, let database = resolveDatabase() else { return }
        let sub = CKDatabaseSubscription(subscriptionID: Self.subscriptionID)
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        sub.notificationInfo = info

        do {
            _ = try await database.save(sub)
            subscriptionRegistered = true
        } catch {
            subscriptionRegistered = true
        }
    }

    public func fetchSession() async -> APIPlaybackSessionData? {
        guard let database = resolveDatabase() else { return nil }
        let recordID = CKRecord.ID(recordName: Self.recordName)
        do {
            let record = try await database.record(for: recordID)
            return decodeRecord(record)
        } catch {
            return nil
        }
    }

    public func saveSession(_ data: APIPlaybackSessionData) async {
        guard let database = resolveDatabase() else { return }
        let recordID = CKRecord.ID(recordName: Self.recordName)
        let record: CKRecord
        if let existing = try? await database.record(for: recordID) {
            record = existing
        } else {
            record = CKRecord(recordType: Self.recordType, recordID: recordID)
        }

        record["deviceId"] = data.device_id as CKRecordValue
        record["deviceName"] = data.device_name as CKRecordValue
        record["devicePlatform"] = data.device_platform as CKRecordValue
        if let pid = data.podcast_id {
            record["podcastId"] = pid as CKRecordValue
        }
        record["podcastTitle"] = data.podcast_title as CKRecordValue
        record["podcastArtworkUrl"] = data.podcast_artwork_url as CKRecordValue?
        record["feedUrl"] = data.feed_url as CKRecordValue?
        record["episodeGuid"] = data.episode_guid as CKRecordValue
        record["episodeTitle"] = data.episode_title as CKRecordValue
        record["enclosureUrl"] = data.enclosure_url as CKRecordValue
        record["episodeLink"] = data.episode_link as CKRecordValue?
        record["positionSecs"] = data.position_secs as CKRecordValue
        if let dur = data.duration_secs {
            record["durationSecs"] = dur as CKRecordValue
        } else {
            record["durationSecs"] = nil
        }
        record["playbackRate"] = data.playback_rate as CKRecordValue
        record["isPlaying"] = (data.is_playing ? 1 : 0) as CKRecordValue
        record["playbackSource"] = data.playback_source as CKRecordValue
        record["updatedAt"] = Date() as CKRecordValue

        _ = try? await database.modifyRecords(saving: [record], deleting: [], savePolicy: .changedKeys)
    }

    public func clearSession(onlyIfOwnedBy deviceId: String) async {
        guard let database = resolveDatabase() else { return }
        let recordID = CKRecord.ID(recordName: Self.recordName)
        guard let existing = try? await database.record(for: recordID),
              (existing["deviceId"] as? String) == deviceId else {
            return
        }
        _ = try? await database.deleteRecord(withID: recordID)
    }

    private func decodeRecord(_ record: CKRecord) -> APIPlaybackSessionData? {
        guard let deviceId = record["deviceId"] as? String,
              let deviceName = record["deviceName"] as? String,
              let podcastTitle = record["podcastTitle"] as? String,
              let episodeGuid = record["episodeGuid"] as? String,
              let episodeTitle = record["episodeTitle"] as? String,
              let enclosureUrl = record["enclosureUrl"] as? String else {
            return nil
        }

        let platform = (record["devicePlatform"] as? String) ?? "ios"
        let positionSecs = (record["positionSecs"] as? Double) ?? 0
        let durationSecs = record["durationSecs"] as? Int
        let rate = (record["playbackRate"] as? Double) ?? 1.0
        let isPlaying = ((record["isPlaying"] as? Int) ?? 0) != 0
        let source = (record["playbackSource"] as? String) ?? "standalone"
        let updatedAt = (record["updatedAt"] as? Date) ?? record.modificationDate ?? Date()

        var livePos = max(0, positionSecs)
        if isPlaying {
            let elapsed = max(0, min(120, Date().timeIntervalSince(updatedAt)))
            livePos += elapsed * max(0.5, min(3.0, rate))
        }
        if let dur = durationSecs, dur > 0 {
            livePos = min(livePos, Double(dur))
        }

        return APIPlaybackSessionData(
            device_id: deviceId,
            device_name: deviceName,
            device_platform: platform,
            podcast_id: record["podcastId"] as? Int,
            podcast_title: podcastTitle,
            podcast_artwork_url: record["podcastArtworkUrl"] as? String,
            feed_url: record["feedUrl"] as? String,
            episode_guid: episodeGuid,
            episode_title: episodeTitle,
            enclosure_url: enclosureUrl,
            episode_link: record["episodeLink"] as? String,
            position_secs: positionSecs,
            live_position_secs: livePos,
            duration_secs: durationSecs,
            playback_rate: rate,
            is_playing: isPlaying,
            playback_source: source,
            updated_at: SyncManager.formatISO8601(updatedAt)
        )
    }
}
