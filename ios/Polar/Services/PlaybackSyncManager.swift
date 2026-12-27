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

/// Real-time cross-device playback synchronization & 1-tap Handoff ("Listen Here") coordinator.
/// Streams live playback updates over SSE (`/api/v1/playback/events`) with graceful polling fallback,
/// publishes local play/pause/seek/heartbeats, and auto-pauses when another device takes over.
@Observable
@MainActor
public final class PlaybackSyncManager {
    public static let shared = PlaybackSyncManager()

    /// Non-nil when another Polar device is currently playing (or recently paused) an episode.
    public var remoteSession: RemotePlaybackSession?
    public var isTransferring: Bool = false
    public var isConnectedSSE: Bool = false

    @ObservationIgnored private var sseTask: Task<Void, Never>?
    @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
    @ObservationIgnored private var fallbackPollTask: Task<Void, Never>?
    @ObservationIgnored private var isForegroundActive: Bool = false
    @ObservationIgnored private var dismissedKey: String?
    @ObservationIgnored private var lastPublishAt: Date = .distantPast
    @ObservationIgnored private let sseDecoder = JSONDecoder()

    private init() {}

    // MARK: - Lifecycle

    public func start() {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return
        }
        #endif
        guard !APIClient.shared.apiKey.isEmpty else { return }
        isForegroundActive = true

        Task {
            await refreshSession()
        }

        startSSELoopIfNeeded()
        startHeartbeatLoopIfNeeded()
        startFallbackPollLoopIfNeeded()
    }

    public func pauseForegroundStreaming() {
        isForegroundActive = false
        sseTask?.cancel()
        sseTask = nil
        isConnectedSSE = false
        fallbackPollTask?.cancel()
        fallbackPollTask = nil

        // Keep the lightweight heartbeat alive ONLY while audio continues playing in the background
        if !AudioManager.shared.isPlaying {
            heartbeatTask?.cancel()
            heartbeatTask = nil
        }
    }

    // MARK: - Local Event Publishing

    public func publishLocalState(force: Bool = false) {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return
        }
        #endif
        guard !APIClient.shared.apiKey.isEmpty else { return }
        guard let ep = AudioManager.shared.currentEpisode, !ep.enclosureUrl.isEmpty else { return }

        if force {
            // User explicitly started playing locally -> clear any remote handoff banner
            remoteSession = nil
            startHeartbeatLoopIfNeeded()
        }

        let position = AudioManager.shared.currentTime
        let duration = AudioManager.shared.duration > 0 ? Int(AudioManager.shared.duration) : ep.durationSecs
        let rate = AudioManager.shared.playbackRate
        let isPlaying = AudioManager.shared.isPlaying
        let source = AudioManager.shared.playbackSource.serialized
        lastPublishAt = Date()

        Task {
            do {
                let response = try await APIClient.shared.updatePlaybackSession(
                    episode: ep,
                    positionSecs: position,
                    durationSecs: duration,
                    playbackRate: rate,
                    isPlaying: isPlaying,
                    playbackSource: source,
                    force: force
                )
                applyServerResponse(response)
            } catch {
                // Silent resilience when offline; next heartbeat/reconnect will catch up
            }
        }
    }

    public func clearLocalSession() {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return
        }
        #endif
        guard !APIClient.shared.apiKey.isEmpty else { return }
        Task {
            try? await APIClient.shared.clearPlaybackSession(force: false)
        }
    }

    // MARK: - 1-Tap Handoff ("Listen Here")

    public func transferPlaybackHere(modelContext: ModelContext? = nil) async {
        guard !isTransferring else { return }
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive, let remote = remoteSession {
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

        guard !APIClient.shared.apiKey.isEmpty else { return }
        isTransferring = true
        defer { isTransferring = false }

        do {
            let resp = try await APIClient.shared.handoffPlaybackSession()
            guard let session = resp.session else {
                remoteSession = nil
                return
            }

            let source = PlaybackSource.fromSerialized(session.playback_source)
            if case .playlist(let playlistId) = source, let ctx = modelContext {
                var desc = FetchDescriptor<PlaylistItem>(predicate: #Predicate { $0.id == playlistId })
                desc.fetchLimit = 1
                if let playlist = try? ctx.fetch(desc).first {
                    PlaylistManager.shared.setActivePlaylist(playlist)
                }
            }

            let playable = PlayableEpisode(
                podcastId: session.podcast_id ?? 0,
                podcastTitle: session.podcast_title,
                podcastArtworkUrl: session.podcast_artwork_url,
                episodeGuid: session.episode_guid,
                episodeTitle: session.episode_title,
                enclosureUrl: session.enclosure_url,
                durationSecs: session.duration_secs,
                feedUrl: session.feed_url,
                episodeLink: session.episode_link
            )

            // Save latest synced progress before starting local playback
            AudioManager.shared.saveSavedProgress(
                for: playable.episodeGuid,
                time: session.position_secs,
                podcastId: playable.podcastId,
                durationSecs: session.duration_secs.map(Double.init),
                updatedAt: Date(),
                isSynced: true
            )

            AudioManager.shared.setRate(Float(session.playback_rate))
            AudioManager.shared.play(episode: playable, startAt: session.position_secs, source: source)
            remoteSession = nil
            dismissedKey = nil

            #if canImport(UIKit)
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred()
            #endif

            if let ctx = modelContext {
                Task(priority: .utility) {
                    await SyncManager.shared.sync(modelContext: ctx, force: false)
                }
            }
        } catch {
            // If session vanished on server, clear stale remote state
            await refreshSession()
        }
    }

    public func dismissRemoteSession() {
        if let remote = remoteSession {
            dismissedKey = "\(remote.deviceId)|\(remote.episodeGuid)|\(remote.updatedAtRaw)"
        }
        remoteSession = nil
    }

    // MARK: - Server Fetch & Reconciliation

    public func refreshSession() async {
        guard !APIClient.shared.apiKey.isEmpty else { return }
        do {
            let resp = try await APIClient.shared.fetchPlaybackSession()
            applyServerResponse(resp)
        } catch {
            // Offline or unreachable
        }
    }

    private func applyServerResponse(_ response: APIPlaybackSessionResponse) {
        let localId = APIClient.shared.deviceId

        guard let session = response.session else {
            remoteSession = nil
            return
        }

        // If this device owns the session, clear remote banner
        if session.device_id == localId {
            remoteSession = nil
            return
        }

        // Another device owns the session!
        // 1. If we were superseded or the other device is actively playing, auto-pause local playback
        if (response.superseded || session.is_playing) && AudioManager.shared.isPlaying {
            AudioManager.shared.pauseForRemoteTakeover()
        }

        // 2. Mirror remote episode progress locally so My Flow & lists stay accurate immediately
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

        // 3. Drop stale sessions (paused > 30 min ago, or playing with no heartbeat for > 3 min)
        if let serverNow = SyncManager.parseServerDate(response.server_now),
           let updated = SyncManager.parseServerDate(session.updated_at) {
            let age = serverNow.timeIntervalSince(updated)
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

    // MARK: - SSE & Heartbeat Background Loops

    private func startSSELoopIfNeeded() {
        guard sseTask == nil else { return }
        sseTask = Task { [weak self] in
            var retryDelay: UInt64 = 2
            while !Task.isCancelled {
                guard let self else { break }
                if !self.isForegroundActive || APIClient.shared.apiKey.isEmpty {
                    break
                }
                do {
                    let req = try APIClient.shared.makePlaybackEventsRequest()
                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                        throw URLError(.badServerResponse)
                    }
                    self.isConnectedSSE = true
                    retryDelay = 2

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard line.hasPrefix("data:") else { continue }
                        let jsonStr = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let data = jsonStr.data(using: .utf8),
                              let decoded = try? self.sseDecoder.decode(APIPlaybackSessionResponse.self, from: data) else {
                            continue
                        }
                        self.applyServerResponse(decoded)
                    }
                } catch {
                    // Network dropped or server restarted; retry with backoff
                }
                self.isConnectedSSE = false
                if Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: retryDelay * 1_000_000_000)
                retryDelay = min(15, retryDelay * 2)
            }
            self?.isConnectedSSE = false
            self?.sseTask = nil
        }
    }

    private func startHeartbeatLoopIfNeeded() {
        guard heartbeatTask == nil else { return }
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { break }
                if AudioManager.shared.isPlaying {
                    if Date().timeIntervalSince(self.lastPublishAt) >= 4.0 {
                        self.publishLocalState(force: false)
                    }
                } else if !self.isForegroundActive {
                    break
                }
            }
            self?.heartbeatTask = nil
        }
    }

    private func startFallbackPollLoopIfNeeded() {
        guard fallbackPollTask == nil else { return }
        fallbackPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard let self, !Task.isCancelled, self.isForegroundActive else { break }
                if !self.isConnectedSSE {
                    await self.refreshSession()
                }
            }
            self?.fallbackPollTask = nil
        }
    }
}
