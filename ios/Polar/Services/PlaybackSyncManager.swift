import Foundation
import SwiftData
import SwiftUI
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// Represents an active or recently paused playback session running on ANOTHER Polar device (e.g. Mac ↔ iPhone).
public struct RemotePlaybackSession: Equatable, Identifiable {
    public var id: String { "\(deviceId)_\(episodeGuid)" }
    public let deviceId: String
    public let deviceName: String
    public let devicePlatform: String
    public let podcastId: Int?
    public let podcastTitle: String
    public let podcastArtworkUrl: String?
    public let feedUrl: String?
    public let episodeGuid: String
    public let episodeTitle: String
    public let enclosureUrl: String
    public let episodeLink: String?
    public let basePositionSecs: Double
    public let durationSecs: Int?
    public let playbackRate: Double
    public let isPlaying: Bool
    public let playbackSource: String
    public let updatedAtRaw: String
    public let receivedAt: Date

    public init(from api: APIPlaybackSessionData, receivedAt: Date = Date()) {
        self.deviceId = api.device_id
        self.deviceName = api.device_name
        self.devicePlatform = api.device_platform
        self.podcastId = api.podcast_id
        self.podcastTitle = api.podcast_title
        self.podcastArtworkUrl = api.podcast_artwork_url
        self.feedUrl = api.feed_url
        self.episodeGuid = api.episode_guid
        self.episodeTitle = api.episode_title
        self.enclosureUrl = api.enclosure_url
        self.episodeLink = api.episode_link
        self.basePositionSecs = api.live_position_secs
        self.durationSecs = api.duration_secs
        self.playbackRate = api.playback_rate
        self.isPlaying = api.is_playing
        self.playbackSource = api.playback_source
        self.updatedAtRaw = api.updated_at
        self.receivedAt = receivedAt
    }

    public var deviceSymbol: String {
        switch devicePlatform.lowercased() {
        case "macos": return "laptopcomputer"
        case "ipados": return "ipad"
        case "ios": return "iphone"
        default: return "globe"
        }
    }

    public var statusText: String {
        isPlaying ? "Playing on \(deviceName)" : "Paused on \(deviceName)"
    }

    /// Extrapolated live playback position in seconds, safe against clock skew.
    public func estimatedPosition(at now: Date = Date()) -> Double {
        var pos = max(0, basePositionSecs)
        if isPlaying {
            let elapsed = max(0, min(120, now.timeIntervalSince(receivedAt)))
            pos += elapsed * max(0.5, min(3.0, playbackRate))
        }
        if let dur = durationSecs, dur > 0 {
            pos = min(pos, Double(dur))
        }
        return pos
    }
}

/// 100% Serverless Hybrid Cross-Device Playback Sync & Handoff Coordinator:
/// 1. Local Wi-Fi/BLE (`MultipeerConnectivity`, encrypted + iCloud Keychain secret): ~80ms Spotify-like sync & instant auto-pause.
/// 2. CloudKit Private DB (`ActivePlaybackSession` CKRecord + silent push): works anywhere on cellular/away from home.
/// 3. Apple Handoff (`NSUserActivity` `"ch.minguely.polar.playback"`): instant Dock / App Switcher handoff even when the app isn't open.
@Observable
@MainActor
public final class PlaybackSyncManager {
    public static let shared = PlaybackSyncManager()
    public static let handoffActivityType = "ch.minguely.polar.playback"

    /// Non-nil when another Polar device is currently playing (or recently paused) an episode.
    public var remoteSession: RemotePlaybackSession?
    public var isTransferring: Bool = false
    public var connectedLocalPeers: [String] = []

    @ObservationIgnored private var localPeer: LocalPeerPlaybackTransport?
    @ObservationIgnored private let cloudKit = CloudKitPlaybackTransport()
    @ObservationIgnored private var currentHandoffActivity: NSUserActivity?

    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var isForegroundActive: Bool = false
    @ObservationIgnored private var dismissedKey: String?
    @ObservationIgnored private var lastCloudSaveAt: Date = .distantPast
    @ObservationIgnored private var lastLocalBroadcastAt: Date = .distantPast

    private init() {}

    private func ensureLocalPeer() -> LocalPeerPlaybackTransport {
        if let existing = localPeer {
            return existing
        }
        let transport = LocalPeerPlaybackTransport()
        transport.onEnvelopeReceived = { [weak self] envelope in
            Task { @MainActor in
                self?.handlePeerEnvelope(envelope)
            }
        }
        transport.onConnectedPeersChanged = { [weak self] peers in
            Task { @MainActor in
                self?.connectedLocalPeers = peers
                if !peers.isEmpty, AudioManager.shared.currentEpisode != nil {
                    self?.publishLocalState(force: false, localOnly: true)
                }
            }
        }
        localPeer = transport
        return transport
    }

    // MARK: - Lifecycle

    public func start() {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return
        }
        #endif
        isForegroundActive = true
        ensureLocalPeer().start()

        Task {
            await cloudKit.ensurePushSubscription()
            await refreshFromCloudKit()
        }

        startHeartbeatLoopIfNeeded()
        startFallbackPollLoopIfNeeded()
    }

    public func pauseForegroundStreaming() {
        isForegroundActive = false
        pollTask?.cancel()
        pollTask = nil

        if !AudioManager.shared.isPlaying {
            localPeer?.stop()
            heartbeatTask?.cancel()
            heartbeatTask = nil
            currentHandoffActivity?.invalidate()
            currentHandoffActivity = nil
        }
    }

    /// Invoked by `PolarAppDelegate` when a CloudKit silent push notification arrives.
    public func handleRemoteNotification(userInfo: [AnyHashable: Any]) async -> Bool {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return false
        }
        #endif
        await refreshFromCloudKit()
        return true
    }

    // MARK: - Local Event Publishing

    public func publishLocalState(force: Bool = false, localOnly: Bool = false) {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return
        }
        #endif
        guard let ep = AudioManager.shared.currentEpisode, !ep.enclosureUrl.isEmpty else { return }

        if force {
            remoteSession = nil
            startHeartbeatLoopIfNeeded()
        }

        let payload = buildLocalSessionData(for: ep)
        lastLocalBroadcastAt = Date()

        // 1. Instant ~80ms Local Wi-Fi / BLE broadcast
        let envelope = PeerPlaybackEnvelope(
            kind: force ? .handoffClaim : .stateUpdate,
            session: payload,
            senderDeviceId: APIClient.shared.deviceId,
            sentAt: Date()
        )
        localPeer?.broadcast(envelope)

        // 2. Native Apple Handoff (macOS Dock / iOS App Switcher)
        updateHandoffActivity(with: payload)

        // 3. CloudKit Private DB record (immediate on play/pause/seek/handoff, throttled to ~15s during passive playback)
        if !localOnly {
            let shouldPushCloud = force || !payload.is_playing || Date().timeIntervalSince(lastCloudSaveAt) >= 14.0
            if shouldPushCloud {
                lastCloudSaveAt = Date()
                Task {
                    await cloudKit.saveSession(payload)
                }
            }
        }
    }

    public func clearLocalSession() {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return
        }
        #endif
        currentHandoffActivity?.invalidate()
        currentHandoffActivity = nil

        localPeer?.broadcast(
            PeerPlaybackEnvelope(
                kind: .clearSession,
                session: nil,
                senderDeviceId: APIClient.shared.deviceId,
                sentAt: Date()
            )
        )
        let myId = APIClient.shared.deviceId
        Task {
            await cloudKit.clearSession(onlyIfOwnedBy: myId)
        }
    }

    // MARK: - 1-Tap Handoff ("Listen Here")

    public func transferPlaybackHere(modelContext: ModelContext? = nil) async {
        guard !isTransferring else { return }
        guard let remote = remoteSession else { return }

        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            let playable = PlayableEpisode(
                podcastId: remote.podcastId ?? 0,
                podcastTitle: remote.podcastTitle,
                podcastArtworkUrl: remote.podcastArtworkUrl,
                episodeGuid: remote.episodeGuid,
                episodeTitle: remote.episodeTitle,
                enclosureUrl: remote.enclosureUrl,
                durationSecs: remote.durationSecs,
                feedUrl: remote.feedUrl,
                episodeLink: remote.episodeLink
            )
            AudioManager.shared.currentEpisode = playable
            AudioManager.shared.currentTime = remote.estimatedPosition()
            AudioManager.shared.duration = Double(remote.durationSecs ?? 0)
            remoteSession = nil
            return
        }
        #endif

        isTransferring = true
        defer { isTransferring = false }

        // Check if CloudKit has an even fresher position if not on local peer
        var effectiveRemote = remote
        if connectedLocalPeers.isEmpty, let latest = await cloudKit.fetchSession(),
           latest.episode_guid == remote.episodeGuid,
           latest.device_id != APIClient.shared.deviceId {
            effectiveRemote = RemotePlaybackSession(from: latest, receivedAt: Date())
        }

        let targetPos = effectiveRemote.estimatedPosition()
        await startLocalPlaybackFromRemote(effectiveRemote, at: targetPos, modelContext: modelContext)
    }

    /// Handles incoming Apple Handoff (`NSUserActivity`) when the user clicks the Polar Dock/Switcher icon.
    public func handleUserActivity(_ activity: NSUserActivity, modelContext: ModelContext) {
        guard activity.activityType == Self.handoffActivityType,
              let info = activity.userInfo,
              let episodeGuid = info["episodeGuid"] as? String,
              let episodeTitle = info["episodeTitle"] as? String,
              let podcastTitle = info["podcastTitle"] as? String,
              let enclosureUrl = info["enclosureUrl"] as? String,
              !enclosureUrl.isEmpty else {
            return
        }

        let positionSecs = (info["positionSecs"] as? Double) ?? 0
        let durationSecs = info["durationSecs"] as? Int
        let rate = (info["playbackRate"] as? Double) ?? 1.0
        let sourceRaw = (info["playbackSource"] as? String) ?? "standalone"

        let synthetic = APIPlaybackSessionData(
            device_id: (info["deviceId"] as? String) ?? "handoff-peer",
            device_name: (info["deviceName"] as? String) ?? "Other Device",
            device_platform: (info["devicePlatform"] as? String) ?? "ios",
            podcast_id: info["podcastId"] as? Int,
            podcast_title: podcastTitle,
            podcast_artwork_url: info["podcastArtworkUrl"] as? String,
            feed_url: info["feedUrl"] as? String,
            episode_guid: episodeGuid,
            episode_title: episodeTitle,
            enclosure_url: enclosureUrl,
            episode_link: info["episodeLink"] as? String,
            position_secs: positionSecs,
            live_position_secs: positionSecs,
            duration_secs: durationSecs,
            playback_rate: rate,
            is_playing: true,
            playback_source: sourceRaw,
            updated_at: SyncManager.formatISO8601(Date())
        )
        let remote = RemotePlaybackSession(from: synthetic, receivedAt: Date())
        Task {
            await startLocalPlaybackFromRemote(remote, at: positionSecs, modelContext: modelContext)
        }
    }

    private func startLocalPlaybackFromRemote(
        _ remote: RemotePlaybackSession,
        at positionSecs: Double,
        modelContext: ModelContext?
    ) async {
        let source = PlaybackSource.fromSerialized(remote.playbackSource)
        if case .playlist(let playlistId) = source, let ctx = modelContext {
            var desc = FetchDescriptor<PlaylistItem>(predicate: #Predicate { $0.id == playlistId })
            desc.fetchLimit = 1
            if let playlist = try? ctx.fetch(desc).first {
                PlaylistManager.shared.setActivePlaylist(playlist)
            }
        }

        let resolvedPodId: Int
        if let pid = remote.podcastId, pid > 0 {
            resolvedPodId = pid
        } else if let feed = remote.feedUrl, !feed.isEmpty {
            resolvedPodId = PodcastItem.stableId(forFeedUrl: feed)
        } else {
            resolvedPodId = 0
        }

        let playable = PlayableEpisode(
            podcastId: resolvedPodId,
            podcastTitle: remote.podcastTitle,
            podcastArtworkUrl: remote.podcastArtworkUrl,
            episodeGuid: remote.episodeGuid,
            episodeTitle: remote.episodeTitle,
            enclosureUrl: remote.enclosureUrl,
            durationSecs: remote.durationSecs,
            feedUrl: remote.feedUrl,
            episodeLink: remote.episodeLink
        )

        AudioManager.shared.saveSavedProgress(
            for: playable.episodeGuid,
            time: positionSecs,
            podcastId: resolvedPodId,
            durationSecs: remote.durationSecs.map(Double.init),
            updatedAt: Date(),
            isSynced: true
        )

        AudioManager.shared.setRate(Float(remote.playbackRate))
        AudioManager.shared.play(episode: playable, startAt: positionSecs, source: source)
        remoteSession = nil
        dismissedKey = nil

        // Broadcast claim immediately over Local Peer + CloudKit so the previous device auto-pauses
        publishLocalState(force: true, localOnly: false)

        #if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        #endif
    }

    public func dismissRemoteSession() {
        if let remote = remoteSession {
            dismissedKey = "\(remote.deviceId)|\(remote.episodeGuid)|\(remote.updatedAtRaw)"
        }
        remoteSession = nil
    }

    // MARK: - Receiving Updates (Local Peer + CloudKit)

    public func refreshFromCloudKit() async {
        guard let session = await cloudKit.fetchSession() else {
            // Only clear if we don't have a fresh local peer update in the last 15s
            if let existing = remoteSession, Date().timeIntervalSince(existing.receivedAt) > 15 {
                remoteSession = nil
            }
            return
        }
        applyIncomingSession(session, isExplicitTakeover: false)
    }

    private func handlePeerEnvelope(_ envelope: PeerPlaybackEnvelope) {
        guard envelope.senderDeviceId != APIClient.shared.deviceId else { return }

        switch envelope.kind {
        case .clearSession:
            if remoteSession?.deviceId == envelope.senderDeviceId {
                remoteSession = nil
            }
        case .stateUpdate:
            if let session = envelope.session {
                applyIncomingSession(session, isExplicitTakeover: false)
            }
        case .handoffClaim:
            if let session = envelope.session {
                applyIncomingSession(session, isExplicitTakeover: true)
            }
        }
    }

    private func applyIncomingSession(_ session: APIPlaybackSessionData, isExplicitTakeover: Bool) {
        let localId = APIClient.shared.deviceId
        if session.device_id == localId {
            remoteSession = nil
            return
        }

        // Auto-pause local playback if another device explicitly claimed handoff or started actively playing
        if (isExplicitTakeover || session.is_playing) && AudioManager.shared.isPlaying {
            AudioManager.shared.pauseForRemoteTakeover()
        }

        // Mirror remote episode progress locally so My Flow & lists stay accurate immediately
        if session.live_position_secs > 5 {
            let serverUpdated = SyncManager.parseServerDate(session.updated_at) ?? Date()
            AudioManager.shared.saveSavedProgress(
                for: session.episode_guid,
                time: session.live_position_secs,
                podcastId: session.podcast_id ?? 0,
                durationSecs: session.duration_secs.map(Double.init),
                updatedAt: serverUpdated,
                isSynced: true
            )
        }

        // Drop stale sessions (paused > 30 min ago, or playing with no update for > 3 min)
        if let updated = SyncManager.parseServerDate(session.updated_at) {
            let age = Date().timeIntervalSince(updated)
            let maxAge: TimeInterval = session.is_playing ? 180 : 1800
            if age > maxAge {
                remoteSession = nil
                return
            }
        }

        let key = "\(session.device_id)|\(session.episode_guid)|\(session.updated_at)"
        if dismissedKey == key && !session.is_playing {
            return
        }

        remoteSession = RemotePlaybackSession(from: session, receivedAt: Date())
    }

    // MARK: - Helpers & Timers

    private func buildLocalSessionData(for ep: PlayableEpisode) -> APIPlaybackSessionData {
        let pos = max(0, AudioManager.shared.currentTime)
        let dur = AudioManager.shared.duration > 0 ? Int(AudioManager.shared.duration) : ep.durationSecs
        return APIPlaybackSessionData(
            device_id: APIClient.shared.deviceId,
            device_name: APIClient.shared.deviceName,
            device_platform: APIClient.shared.devicePlatform,
            podcast_id: ep.podcastId > 0 ? ep.podcastId : nil,
            podcast_title: ep.podcastTitle,
            podcast_artwork_url: ep.podcastArtworkUrl,
            feed_url: ep.feedUrl,
            episode_guid: ep.episodeGuid,
            episode_title: ep.episodeTitle,
            enclosure_url: ep.enclosureUrl,
            episode_link: ep.episodeLink,
            position_secs: pos,
            live_position_secs: pos,
            duration_secs: dur,
            playback_rate: Double(AudioManager.shared.playbackRate),
            is_playing: AudioManager.shared.isPlaying,
            playback_source: AudioManager.shared.playbackSource.serialized,
            updated_at: SyncManager.formatISO8601(Date())
        )
    }

    private func updateHandoffActivity(with session: APIPlaybackSessionData) {
        guard session.is_playing else {
            currentHandoffActivity?.invalidate()
            currentHandoffActivity = nil
            return
        }

        let activity = currentHandoffActivity ?? NSUserActivity(activityType: Self.handoffActivityType)
        activity.title = "Listen to \(session.episode_title)"
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        var info: [String: Any] = [
            "deviceId": session.device_id,
            "deviceName": session.device_name,
            "devicePlatform": session.device_platform,
            "podcastTitle": session.podcast_title,
            "episodeGuid": session.episode_guid,
            "episodeTitle": session.episode_title,
            "enclosureUrl": session.enclosure_url,
            "positionSecs": session.position_secs,
            "playbackRate": session.playback_rate,
            "playbackSource": session.playback_source
        ]
        if let pid = session.podcast_id { info["podcastId"] = pid }
        if let art = session.podcast_artwork_url { info["podcastArtworkUrl"] = art }
        if let feed = session.feed_url { info["feedUrl"] = feed }
        if let link = session.episode_link { info["episodeLink"] = link }
        if let dur = session.duration_secs { info["durationSecs"] = dur }

        activity.userInfo = info
        activity.needsSave = true
        activity.becomeCurrent()
        currentHandoffActivity = activity
    }

    private func startHeartbeatLoopIfNeeded() {
        guard heartbeatTask == nil else { return }
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { break }
                if AudioManager.shared.isPlaying {
                    if Date().timeIntervalSince(self.lastLocalBroadcastAt) >= 4.0 {
                        self.publishLocalState(force: false, localOnly: false)
                    }
                } else if !self.isForegroundActive {
                    break
                }
            }
            self?.heartbeatTask = nil
        }
    }

    private func startFallbackPollLoopIfNeeded() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, !Task.isCancelled, self.isForegroundActive else { break }
                // Poll CloudKit periodically when not actively connected via local peer
                if self.connectedLocalPeers.isEmpty {
                    await self.refreshFromCloudKit()
                }
            }
            self?.pollTask = nil
        }
    }
}
