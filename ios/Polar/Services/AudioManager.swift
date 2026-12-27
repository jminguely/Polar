import Foundation
import AVFoundation
import MediaPlayer
import SwiftUI
import Observation
import UIKit

public enum PlaybackSource: Codable, Equatable {
    case queue
    case playlist(id: String)
    case podcastFlow(podcastId: Int)
    case standalone

    public var serialized: String {
        switch self {
        case .queue:
            return "queue"
        case .playlist(let id):
            return "playlist:\(id)"
        case .podcastFlow(let podcastId):
            return "podcastFlow:\(podcastId)"
        case .standalone:
            return "standalone"
        }
    }

    public static func fromSerialized(_ raw: String) -> PlaybackSource {
        if raw == "queue" { return .queue }
        if raw.hasPrefix("playlist:") {
            let id = String(raw.dropFirst("playlist:".count))
            if !id.isEmpty { return .playlist(id: id) }
        }
        if raw.hasPrefix("podcastFlow:"),
           let pid = Int(raw.dropFirst("podcastFlow:".count)), pid > 0 {
            return .podcastFlow(podcastId: pid)
        }
        return .standalone
    }
}

public struct SavedEpisodeProgress: Codable, Equatable {
    public var podcastId: Int
    public let episodeGuid: String
    public var progressSecs: Double
    public var durationSecs: Double?
    public var updatedAt: Date
    public var isSynced: Bool

    public init(
        podcastId: Int,
        episodeGuid: String,
        progressSecs: Double,
        durationSecs: Double? = nil,
        updatedAt: Date = Date(),
        isSynced: Bool = false
    ) {
        self.podcastId = podcastId
        self.episodeGuid = episodeGuid
        self.progressSecs = progressSecs
        self.durationSecs = durationSecs
        self.updatedAt = updatedAt
        self.isSynced = isSynced
    }
}

public struct PlayableEpisode: Codable, Equatable, Identifiable {
    public var id: String { episodeGuid }
    public let podcastId: Int
    public let podcastTitle: String
    public let podcastArtworkUrl: String?
    public let episodeGuid: String
    public let episodeTitle: String
    public let enclosureUrl: String
    public let durationSecs: Int?
    public let feedUrl: String?
    public let episodeLink: String?

    public init(
        podcastId: Int,
        podcastTitle: String,
        podcastArtworkUrl: String? = nil,
        episodeGuid: String,
        episodeTitle: String,
        enclosureUrl: String,
        durationSecs: Int? = nil,
        feedUrl: String? = nil,
        episodeLink: String? = nil
    ) {
        self.podcastId = podcastId
        self.podcastTitle = podcastTitle
        self.podcastArtworkUrl = podcastArtworkUrl
        self.episodeGuid = episodeGuid
        self.episodeTitle = episodeTitle
        self.enclosureUrl = enclosureUrl
        self.durationSecs = durationSecs
        self.feedUrl = feedUrl
        self.episodeLink = episodeLink
    }

    public func withPodcastId(_ newPodcastId: Int) -> PlayableEpisode {
        PlayableEpisode(
            podcastId: newPodcastId,
            podcastTitle: podcastTitle,
            podcastArtworkUrl: podcastArtworkUrl,
            episodeGuid: episodeGuid,
            episodeTitle: episodeTitle,
            enclosureUrl: enclosureUrl,
            durationSecs: durationSecs,
            feedUrl: feedUrl,
            episodeLink: episodeLink
        )
    }
}

@Observable
public final class AudioManager {
    public static let shared = AudioManager()

    public var currentEpisode: PlayableEpisode?
    public var playbackSource: PlaybackSource = .standalone
    public var currentPalette: ArtworkPalette = .default
    public var currentChapters: [PodcastChapter] = []
    public var currentChapter: PodcastChapter? {
        currentChapters.last(where: { currentTime >= $0.startTime })
    }
    public var isPlaying: Bool = false
    public var isLoading: Bool = false
    public var currentTime: Double = 0
    public var duration: Double = 0
    public var playbackRate: Float = 1.0

    /// Live active audio output route (e.g. AirPods Pro, HomePod, iPhone Speaker)
    public var currentOutputRouteName: String = "Speaker"
    public var currentOutputRouteSymbol: String = "airplayaudio"
    public var isExternalAudioOutput: Bool = false

    /// Observable unified per-episode progress store keyed by episodeGuid.
    /// Updated only on discrete playback events (pause, seek, switch, finish, sync, or every 30s)
    /// so list views never re-render at 2Hz during active playback.
    public private(set) var episodeProgressMap: [String: SavedEpisodeProgress] = [:]

    /// Remaining seconds threshold for auto-completing on pause/switch (0 = Off / 100% only; default 30s, clamped to 5% for short episodes)
    public var completionThresholdSeconds: Double = 30.0 {
        didSet {
            UserDefaults.standard.set(completionThresholdSeconds, forKey: kCompletionThresholdKey)
        }
    }

    /// (episode, timeListened, shouldAutoAdvance)
    @ObservationIgnored public var onEpisodeFinished: ((PlayableEpisode, Double, Bool) -> Void)?
    @ObservationIgnored public var onEpisodeSkippedWhileActive: ((PlayableEpisode, PlaybackSource) -> Void)?
    @ObservationIgnored public var onProgressUpdate: ((PlayableEpisode, Double) -> Void)?
    /// Fired on play/resume/pause/seek/rate change so PlaybackSyncManager can push real-time cross-device state.
    /// `force == true` means the user explicitly initiated playback on this device.
    @ObservationIgnored public var onPlaybackStateChanged: ((_ force: Bool) -> Void)?
    @ObservationIgnored public var onPlaybackCleared: (() -> Void)?

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserverToken: Any?
    @ObservationIgnored private var endObserverToken: Any?
    @ObservationIgnored private var failedObserverToken: Any?
    @ObservationIgnored private var timeControlStatusObserver: NSKeyValueObservation?
    @ObservationIgnored private var progressCounter: Int = 0
    @ObservationIgnored private var completedInSessionGuids: Set<String> = []
    @ObservationIgnored private let persistenceQueue = DispatchQueue(label: "ch.minguely.polar.audio.persistence", qos: .utility)

    // MARK: - Persistence Keys
    @ObservationIgnored private let kLastEpisodeKey = "polar_last_played_episode"
    @ObservationIgnored private let kLastTimeKey = "polar_last_played_time"
    @ObservationIgnored private let kLastSourceKey = "polar_last_playback_source"
    @ObservationIgnored private let kEpisodeProgressKey = "polar_episode_progress"
    @ObservationIgnored private let kEpisodeProgressV2Key = "polar_episode_progress_v2"
    @ObservationIgnored private let kPlaybackRateKey = "polar_playback_rate"
    @ObservationIgnored private let kCompletionThresholdKey = "polar_completion_threshold_secs"

    @ObservationIgnored private let artworkImageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 15
        return cache
    }()

    private init() {
        let savedRate = UserDefaults.standard.float(forKey: kPlaybackRateKey)
        if savedRate >= 0.5 && savedRate <= 3.0 {
            playbackRate = savedRate
        } else {
            playbackRate = 1.0
        }

        if UserDefaults.standard.object(forKey: kCompletionThresholdKey) != nil {
            completionThresholdSeconds = UserDefaults.standard.double(forKey: kCompletionThresholdKey)
        } else {
            completionThresholdSeconds = 30.0
        }

        setupAudioSession()
        setupRemoteCommands()
        setupLifecycleObservers()
        loadSavedProgressStore()
        restorePlaybackState()
    }

    private func setupLifecycleObservers() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.savePlaybackState(publishProgress: true)
        }
    }

    // MARK: - Completion Threshold Logic
    public func isWithinCompletionThreshold(currentTime: Double, duration: Double) -> Bool {
        guard completionThresholdSeconds > 0, duration > 0, currentTime > 10 else {
            return false
        }
        let effectiveThreshold = min(completionThresholdSeconds, duration * 0.05)
        let remaining = duration - currentTime
        return remaining <= effectiveThreshold
    }

    private func evaluateCompletionOnStop(for episode: PlayableEpisode, time: Double, duration: Double) -> Bool {
        guard !completedInSessionGuids.contains(episode.episodeGuid) else { return false }
        let effectiveDuration = duration > 0 ? duration : Double(episode.durationSecs ?? 0)
        guard isWithinCompletionThreshold(currentTime: time, duration: effectiveDuration) else {
            return false
        }
        completedInSessionGuids.insert(episode.episodeGuid)
        clearSavedProgress(for: episode.episodeGuid)
        onEpisodeFinished?(episode, time, false)
        return true
    }

    // MARK: - Audio Session Setup & Live Route Tracking
    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
            try session.setActive(true)
        } catch {
            print("Failed to configure AVAudioSession: \(error)")
        }

        refreshCurrentOutputRoute()

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self = self else { return }
            self.refreshCurrentOutputRoute()

            guard let userInfo = notification.userInfo,
                  let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else { return }

            if reason == .oldDeviceUnavailable {
                self.pause()
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self = self,
                  let userInfo = notification.userInfo,
                  let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

            switch type {
            case .began:
                self.pause()
            case .ended:
                if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                    if options.contains(.shouldResume) {
                        self.resume()
                    }
                }
            @unknown default:
                break
            }
        }
    }

    public func refreshCurrentOutputRoute() {
        #if targetEnvironment(macCatalyst)
        currentOutputRouteName = "Mac Audio"
        currentOutputRouteSymbol = "speaker.wave.2.fill"
        isExternalAudioOutput = false
        #else
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard let output = outputs.first else {
            currentOutputRouteName = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
            currentOutputRouteSymbol = "speaker.wave.2.fill"
            isExternalAudioOutput = false
            return
        }

        let name = output.portName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = name.lowercased()

        switch output.portType {
        case .airPlay:
            currentOutputRouteName = name.isEmpty ? "AirPlay" : name
            currentOutputRouteSymbol = lower.contains("homepod") ? "homepod.fill" : "airplayaudio"
            isExternalAudioOutput = true
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE:
            currentOutputRouteName = name.isEmpty ? "Bluetooth" : name
            if lower.contains("airpods max") {
                currentOutputRouteSymbol = "airpodsmax"
            } else if lower.contains("airpods pro") {
                currentOutputRouteSymbol = "airpodspro"
            } else if lower.contains("airpods") {
                currentOutputRouteSymbol = "airpods"
            } else if lower.contains("beats") {
                currentOutputRouteSymbol = "beats.headphones"
            } else {
                currentOutputRouteSymbol = "headphones"
            }
            isExternalAudioOutput = true
        case .headphones, .headsetMic:
            currentOutputRouteName = name.isEmpty ? "Headphones" : name
            currentOutputRouteSymbol = "headphones"
            isExternalAudioOutput = true
        case .carAudio:
            currentOutputRouteName = name.isEmpty ? "CarPlay" : name
            currentOutputRouteSymbol = "car.fill"
            isExternalAudioOutput = true
        case .builtInSpeaker, .builtInReceiver:
            currentOutputRouteName = UIDevice.current.userInterfaceIdiom == .pad ? "iPad Speaker" : "iPhone Speaker"
            currentOutputRouteSymbol = "speaker.wave.2.fill"
            isExternalAudioOutput = false
        default:
            currentOutputRouteName = name.isEmpty ? "Audio Output" : name
            currentOutputRouteSymbol = "airplayaudio"
            isExternalAudioOutput = true
        }
        #endif
    }

    // MARK: - Unified Playback Progress Persistence
    private func loadSavedProgressStore() {
        if let data = UserDefaults.standard.data(forKey: kEpisodeProgressV2Key),
           let decoded = try? JSONDecoder().decode([String: SavedEpisodeProgress].self, from: data) {
            episodeProgressMap = decoded
            return
        }

        if let legacy = UserDefaults.standard.dictionary(forKey: kEpisodeProgressKey) as? [String: Double] {
            var migrated: [String: SavedEpisodeProgress] = [:]
            for (guid, secs) in legacy where secs > 0 {
                migrated[guid] = SavedEpisodeProgress(
                    podcastId: 0,
                    episodeGuid: guid,
                    progressSecs: secs,
                    durationSecs: nil,
                    updatedAt: Date(),
                    isSynced: false
                )
            }
            episodeProgressMap = migrated
            persistProgressStoreAsync()
        }
    }

    private func persistProgressStoreAsync() {
        let snapshot = episodeProgressMap
        let key = kEpisodeProgressV2Key
        persistenceQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
    }

    /// Reads the saved progress for an episode WITHOUT subscribing the calling SwiftUI view to 0.5s `currentTime` ticks.
    public func getSavedProgress(for guid: String) -> Double? {
        return episodeProgressMap[guid]?.progressSecs
    }

    /// Live progress including 0.5s `currentTime` ticks — use ONLY in active player/detail views that need live ticking.
    public func getLiveProgress(for guid: String) -> Double {
        if currentEpisode?.episodeGuid == guid, currentTime > 0 {
            return currentTime
        }
        return episodeProgressMap[guid]?.progressSecs ?? 0
    }

    public func getSavedProgressEntry(for guid: String) -> SavedEpisodeProgress? {
        return episodeProgressMap[guid]
    }

    public func inProgressEntries(for podcastId: Int) -> [SavedEpisodeProgress] {
        return episodeProgressMap.values
            .filter { $0.podcastId == podcastId && $0.progressSecs > 10 }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func unsyncedProgressEntries() -> [SavedEpisodeProgress] {
        return episodeProgressMap.values.filter { !$0.isSynced && $0.podcastId > 0 && $0.progressSecs > 0 }
    }

    public func markProgressSynced(for guids: [String]) {
        var changed = false
        for g in guids {
            if var entry = episodeProgressMap[g], !entry.isSynced {
                entry.isSynced = true
                episodeProgressMap[g] = entry
                changed = true
            }
        }
        if changed {
            persistProgressStoreAsync()
        }
    }

    public func saveSavedProgress(
        for guid: String,
        time: Double,
        podcastId: Int = 0,
        durationSecs: Double? = nil,
        updatedAt: Date = Date(),
        isSynced: Bool = false
    ) {
        let resolvedPodcastId = podcastId > 0 ? podcastId : (episodeProgressMap[guid]?.podcastId ?? 0)
        let resolvedDuration = durationSecs ?? episodeProgressMap[guid]?.durationSecs
        episodeProgressMap[guid] = SavedEpisodeProgress(
            podcastId: resolvedPodcastId,
            episodeGuid: guid,
            progressSecs: max(0, time),
            durationSecs: resolvedDuration,
            updatedAt: updatedAt,
            isSynced: isSynced
        )
        persistProgressStoreAsync()
    }

    /// Merge remote server progress using last-write-wins by updatedAt.
    public func mergeServerProgress(_ remoteItems: [APIEpisodeProgress], finishedGuids: Set<String>) {
        var nextMap = episodeProgressMap
        var changed = false

        for guid in finishedGuids {
            if nextMap.removeValue(forKey: guid) != nil {
                changed = true
            }
        }

        for remote in remoteItems {
            let guid = remote.episode_guid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !guid.isEmpty, remote.progress_secs > 0, !finishedGuids.contains(guid) else { continue }
            let remoteDate = SyncManager.parseServerDate(remote.updated_at) ?? Date.distantPast
            let remoteDur = remote.duration_secs.map(Double.init)

            if let local = nextMap[guid] {
                if remoteDate > local.updatedAt || (local.podcastId == 0 && remote.podcast_id > 0) {
                    let chosenSecs = remoteDate > local.updatedAt ? Double(remote.progress_secs) : local.progressSecs
                    let chosenDate = max(remoteDate, local.updatedAt)
                    nextMap[guid] = SavedEpisodeProgress(
                        podcastId: remote.podcast_id,
                        episodeGuid: guid,
                        progressSecs: chosenSecs,
                        durationSecs: remoteDur ?? local.durationSecs,
                        updatedAt: chosenDate,
                        isSynced: remoteDate >= local.updatedAt
                    )
                    changed = true
                }
            } else {
                nextMap[guid] = SavedEpisodeProgress(
                    podcastId: remote.podcast_id,
                    episodeGuid: guid,
                    progressSecs: Double(remote.progress_secs),
                    durationSecs: remoteDur,
                    updatedAt: remoteDate,
                    isSynced: true
                )
                changed = true
            }
        }

        if changed {
            episodeProgressMap = nextMap
            persistProgressStoreAsync()
        }
    }

    public func clearSavedProgress(for guid: String) {
        if episodeProgressMap.removeValue(forKey: guid) != nil {
            persistProgressStoreAsync()
        }
        if currentEpisode?.episodeGuid == guid {
            UserDefaults.standard.removeObject(forKey: kLastEpisodeKey)
            UserDefaults.standard.removeObject(forKey: kLastTimeKey)
        }
    }

    public func updateCurrentEpisodePodcastId(_ newPodcastId: Int) {
        guard newPodcastId > 0, let ep = currentEpisode, ep.podcastId != newPodcastId else { return }
        let updated = ep.withPodcastId(newPodcastId)
        currentEpisode = updated
        if var entry = episodeProgressMap[ep.episodeGuid] {
            entry.podcastId = newPodcastId
            entry.isSynced = false
            episodeProgressMap[ep.episodeGuid] = entry
            persistProgressStoreAsync()
        }
        savePlaybackState(publishProgress: false)
    }

    public func savePlaybackState(publishProgress: Bool = true) {
        guard let ep = currentEpisode else { return }
        let snapshotTime = currentTime
        let snapshotDuration = duration > 0 ? duration : ep.durationSecs.map(Double.init)
        let snapshotSource = playbackSource
        let epKey = kLastEpisodeKey
        let srcKey = kLastSourceKey
        let timeKey = kLastTimeKey

        persistenceQueue.async {
            if let data = try? JSONEncoder().encode(ep) {
                UserDefaults.standard.set(data, forKey: epKey)
            }
            if let srcData = try? JSONEncoder().encode(snapshotSource) {
                UserDefaults.standard.set(srcData, forKey: srcKey)
            }
            UserDefaults.standard.set(snapshotTime, forKey: timeKey)
        }

        if publishProgress && snapshotTime > 5 && !completedInSessionGuids.contains(ep.episodeGuid) {
            saveSavedProgress(
                for: ep.episodeGuid,
                time: snapshotTime,
                podcastId: ep.podcastId,
                durationSecs: snapshotDuration,
                updatedAt: Date(),
                isSynced: false
            )
        }
    }

    public func restorePlaybackState() {
        guard let data = UserDefaults.standard.data(forKey: kLastEpisodeKey),
              let ep = try? JSONDecoder().decode(PlayableEpisode.self, from: data) else {
            return
        }

        if let srcData = UserDefaults.standard.data(forKey: kLastSourceKey),
           let restoredSource = try? JSONDecoder().decode(PlaybackSource.self, from: srcData) {
            playbackSource = restoredSource
        }

        let savedTime = max(
            UserDefaults.standard.double(forKey: kLastTimeKey),
            episodeProgressMap[ep.episodeGuid]?.progressSecs ?? 0
        )
        currentEpisode = ep
        currentTime = savedTime
        duration = Double(ep.durationSecs ?? 0)
        isPlaying = false
        isLoading = false

        let targetURL: URL?
        if let localURL = DownloadManager.shared.localFileURL(for: ep.episodeGuid) {
            targetURL = localURL
        } else {
            targetURL = URL(string: ep.enclosureUrl)
        }

        guard let url = targetURL else { return }

        let playerItem = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: playerItem)
        player?.automaticallyWaitsToMinimizeStalling = true

        if savedTime > 0 {
            player?.seek(to: CMTime(seconds: savedTime, preferredTimescale: 1))
        }

        setupObservers(for: playerItem)
        updateNowPlayingInfo()
        updatePalette(for: ep)
    }

    // MARK: - Playback Control
    public func play(
        episode: PlayableEpisode,
        startAt: Double = -1,
        source: PlaybackSource = .standalone
    ) {
        if case .playlist = source {
            // Caller already set PlaylistManager active playlist
        } else if PlaylistManager.shared.activePlaylistId != nil {
            PlaylistManager.shared.setActivePlaylist(nil)
        }

        // Check completion threshold or persist progress for the previous episode before switching
        if let prevEp = currentEpisode, prevEp.episodeGuid != episode.episodeGuid {
            let prevTime = currentTime
            let prevDur = duration > 0 ? duration : Double(prevEp.durationSecs ?? 0)
            let didAutoComplete = evaluateCompletionOnStop(for: prevEp, time: prevTime, duration: prevDur)
            if !didAutoComplete && prevTime > 5 {
                savePlaybackState(publishProgress: true)
                onProgressUpdate?(prevEp, prevTime)
            }
        }

        if currentEpisode?.episodeGuid == episode.episodeGuid, let _ = player {
            playbackSource = source
            completedInSessionGuids.remove(episode.episodeGuid)
            if startAt >= 0 {
                seek(to: startAt)
            }
            if !isPlaying {
                resume()
            }
            savePlaybackState(publishProgress: true)
            return
        }

        cleanupPlayer()
        completedInSessionGuids.remove(episode.episodeGuid)
        currentEpisode = episode
        playbackSource = source
        isLoading = true
        progressCounter = 0

        let resolvedStartAt: Double
        let effectiveDur = Double(episode.durationSecs ?? 0)
        if startAt >= 0 {
            resolvedStartAt = startAt
        } else if let saved = episodeProgressMap[episode.episodeGuid]?.progressSecs, saved > 10 {
            if effectiveDur > 0 && isWithinCompletionThreshold(currentTime: saved, duration: effectiveDur) {
                resolvedStartAt = 0
            } else if effectiveDur > 0 && saved >= (effectiveDur - 10) {
                resolvedStartAt = 0
            } else {
                resolvedStartAt = saved
            }
        } else {
            resolvedStartAt = 0
        }

        currentTime = resolvedStartAt
        duration = effectiveDur

        let audioURL: URL?
        if let local = DownloadManager.shared.localFileURL(for: episode.episodeGuid) {
            audioURL = local
        } else {
            audioURL = URL(string: episode.enclosureUrl)
        }

        guard let url = audioURL else {
            isLoading = false
            return
        }

        let playerItem = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: playerItem)
        player?.automaticallyWaitsToMinimizeStalling = true

        if resolvedStartAt > 0 {
            player?.seek(to: CMTime(seconds: resolvedStartAt, preferredTimescale: 1))
        }

        setupObservers(for: playerItem)
        resume()
        savePlaybackState(publishProgress: resolvedStartAt > 10)
        updateNowPlayingInfo()
        updatePalette(for: episode)
    }

    private func updatePalette(for episode: PlayableEpisode?) {
        guard let ep = episode else {
            Task { @MainActor in
                withAnimation(.easeInOut(duration: 0.35)) {
                    self.currentPalette = .default
                    PolarAccentStore.shared.setPodcastAccent(nil)
                }
            }
            return
        }

        Task { @MainActor in
            let palette = await ArtworkColorExtractor.shared.extractPalette(from: ep.podcastArtworkUrl)
            withAnimation(.easeInOut(duration: 0.35)) {
                self.currentPalette = palette
                PolarAccentStore.shared.setPodcastAccent(palette.resolvedAccent)
            }
        }
    }

    public func resume() {
        guard let player = player else { return }
        if let ep = currentEpisode {
            completedInSessionGuids.remove(ep.episodeGuid)
        }
        player.rate = playbackRate
        isPlaying = true
        updateNowPlayingPlaybackState()
        onPlaybackStateChanged?(true)
    }

    public func pause() {
        guard let player = player else { return }
        player.pause()
        isPlaying = false

        if let ep = currentEpisode {
            let effectiveDur = duration > 0 ? duration : Double(ep.durationSecs ?? 0)
            let didAutoComplete = evaluateCompletionOnStop(for: ep, time: currentTime, duration: effectiveDur)
            if !didAutoComplete {
                savePlaybackState(publishProgress: true)
                if currentTime > 5 {
                    onProgressUpdate?(ep, currentTime)
                }
            }
        } else {
            savePlaybackState(publishProgress: false)
        }

        updateNowPlayingPlaybackState()
        onPlaybackStateChanged?(false)
    }

    /// Quietly pauses local playback when another Polar device takes over via Handoff / "Listen Here",
    /// without publishing a pause back to the server that could race with the new owning device.
    public func pauseForRemoteTakeover() {
        guard let player = player else {
            isPlaying = false
            return
        }
        player.pause()
        isPlaying = false
        savePlaybackState(publishProgress: false)
        updateNowPlayingPlaybackState()
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    /// Stop playback and clear the mini-player if the given episode is currently loaded.
    /// If `autoAdvance` is true and playback came from a Flow, Queue, or Playlist, triggers auto-advance.
    public func stopIfPlaying(episodeGuid: String, autoAdvance: Bool = true) {
        guard let active = currentEpisode, active.episodeGuid == episodeGuid else { return }
        let previousSource = playbackSource

        completedInSessionGuids.insert(active.episodeGuid)
        cleanupPlayer()
        isPlaying = false
        isLoading = false
        currentTime = 0
        duration = 0
        currentChapters = []
        currentEpisode = nil
        playbackSource = .standalone
        currentPalette = .default
        Task { @MainActor in
            PolarAccentStore.shared.setPodcastAccent(nil)
        }

        clearSavedProgress(for: active.episodeGuid)
        UserDefaults.standard.removeObject(forKey: kLastEpisodeKey)
        UserDefaults.standard.removeObject(forKey: kLastTimeKey)
        UserDefaults.standard.removeObject(forKey: kLastSourceKey)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        onPlaybackCleared?()

        if autoAdvance {
            onEpisodeSkippedWhileActive?(active, previousSource)
        }
    }

    public func seek(to seconds: Double) {
        guard let player = player else { return }
        let clamped = max(0, min(seconds, duration > 0 ? duration : Double.infinity))
        currentTime = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 1)) { [weak self] _ in
            guard let self = self else { return }
            self.savePlaybackState(publishProgress: true)
            self.updateNowPlayingInfo()
            if let ep = self.currentEpisode, clamped > 5 {
                self.onProgressUpdate?(ep, clamped)
            }
            self.onPlaybackStateChanged?(false)
        }
    }

    public func skipForward(seconds: Double = 30) {
        seek(to: currentTime + seconds)
    }

    public func skipBackward(seconds: Double = 15) {
        seek(to: currentTime - seconds)
    }

    public func setRate(_ rate: Float) {
        playbackRate = rate
        UserDefaults.standard.set(rate, forKey: kPlaybackRateKey)
        if isPlaying {
            player?.rate = rate
        }
        updateNowPlayingInfo()
        onPlaybackStateChanged?(false)
    }

    public func adjustPlaybackRate(by delta: Float) {
        let unclamped = ((playbackRate + delta) * 10).rounded() / 10
        let newRate = max(0.5, min(3.0, unclamped))
        setRate(newRate)
    }

    public func cyclePlaybackRate() {
        let rates: [Float] = [0.8, 1.0, 1.2, 1.5, 2.0]
        if let idx = rates.firstIndex(where: { abs($0 - playbackRate) < 0.05 }) {
            let nextIdx = (idx + 1) % rates.count
            setRate(rates[nextIdx])
        } else {
            setRate(1.0)
        }
    }

    public func setVolume(_ volume: Float) {
        player?.volume = max(0, min(1, volume))
    }

    public func applyAudioEffects() {
        if AudioEffectsManager.shared.isVoiceBoostEnabled {
            player?.volume = 1.0
        }
    }

    private func extractChapters(from item: AVPlayerItem) {
        currentChapters = []
        let asset = item.asset
        Task {
            var extracted: [PodcastChapter] = []
            if let languages = try? await asset.load(.availableChapterLocales), !languages.isEmpty {
                if let groups = try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: languages.map(\.identifier)) {
                    for group in groups {
                        let start = group.timeRange.start.seconds
                        let dur = group.timeRange.duration.seconds
                        var title = "Chapter"
                        for meta in group.items {
                            if let str = try? await meta.load(.stringValue), !str.isEmpty {
                                title = str
                                break
                            }
                        }
                        extracted.append(PodcastChapter(title: title, startTime: start, duration: dur))
                    }
                }
            }

            let sortedChapters = extracted.sorted(by: { $0.startTime < $1.startTime })
            await MainActor.run {
                self.currentChapters = sortedChapters
            }
        }
    }

    // MARK: - Observers
    private func setupObservers(for item: AVPlayerItem) {
        extractChapters(from: item)
        applyAudioEffects()

        timeControlStatusObserver = player?.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let isNowPlaying = (p.timeControlStatus == .playing)
                if self.isPlaying != isNowPlaying {
                    self.isPlaying = isNowPlaying
                    self.updateNowPlayingPlaybackState()
                }
                let waiting = (p.timeControlStatus == .waitingToPlayAtSpecifiedRate)
                if self.isLoading != waiting {
                    self.isLoading = waiting
                }
            }
        }

        // Time observer (every 0.5s) — only updates currentTime/duration; throttles persistence & remote sync
        let interval = CMTime(seconds: 0.5, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        timeObserverToken = player?.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self else { return }
            let secs = time.seconds
            guard !secs.isNaN && !secs.isInfinite else { return }

            self.currentTime = secs
            if self.isLoading {
                self.isLoading = false
            }

            if let itemDuration = self.player?.currentItem?.duration.seconds,
               !itemDuration.isNaN && !itemDuration.isInfinite && itemDuration > 0,
               abs(self.duration - itemDuration) > 0.5 {
                self.duration = itemDuration
            }

            self.progressCounter += 1
            // Save lightweight last-time state off main thread every 10s (20 * 0.5s) without triggering view invalidations
            if self.progressCounter % 20 == 0 {
                self.savePlaybackState(publishProgress: false)
            }
            // Publish unified progress & sync to server every 30s (60 * 0.5s) — pause/seek/switch always publish immediately
            if self.progressCounter % 60 == 0, let ep = self.currentEpisode {
                self.savePlaybackState(publishProgress: true)
                self.onProgressUpdate?(ep, secs)
            }
        }

        endObserverToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, let ep = self.currentEpisode else { return }
            guard !self.completedInSessionGuids.contains(ep.episodeGuid) else { return }
            self.completedInSessionGuids.insert(ep.episodeGuid)
            self.isPlaying = false
            self.clearSavedProgress(for: ep.episodeGuid)
            self.onEpisodeFinished?(ep, self.currentTime, true)
        }

        failedObserverToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notif in
            guard let self = self, let ep = self.currentEpisode else { return }
            print("[AudioManager] Failed to play to end time: \(String(describing: notif.userInfo))")
            if self.duration > 0 && self.currentTime >= (self.duration - 2.0) {
                guard !self.completedInSessionGuids.contains(ep.episodeGuid) else { return }
                self.completedInSessionGuids.insert(ep.episodeGuid)
                self.isPlaying = false
                self.clearSavedProgress(for: ep.episodeGuid)
                self.onEpisodeFinished?(ep, self.currentTime, true)
            }
        }
    }

    private func cleanupPlayer() {
        timeControlStatusObserver?.invalidate()
        timeControlStatusObserver = nil

        if let token = timeObserverToken {
            player?.removeTimeObserver(token)
            timeObserverToken = nil
        }
        if let token = endObserverToken {
            NotificationCenter.default.removeObserver(token)
            endObserverToken = nil
        }
        if let token = failedObserverToken {
            NotificationCenter.default.removeObserver(token)
            failedObserverToken = nil
        }
        player?.pause()
        player = nil
    }

    // MARK: - Lock Screen, Control Center & Headphone Commands
    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            self?.resume()
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            self?.pause()
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.togglePlayPause()
            return .success
        }

        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [30]
        center.skipForwardCommand.addTarget { [weak self] _ in
            self?.skipForward(seconds: 30)
            return .success
        }
        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            self?.skipBackward(seconds: 15)
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            self?.skipForward(seconds: 30)
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.skipBackward(seconds: 15)
            return .success
        }

        center.seekForwardCommand.isEnabled = true
        center.seekForwardCommand.addTarget { [weak self] event in
            guard let seekEvent = event as? MPSeekCommandEvent else { return .commandFailed }
            if seekEvent.type == .beginSeeking {
                self?.skipForward(seconds: 30)
            }
            return .success
        }
        center.seekBackwardCommand.isEnabled = true
        center.seekBackwardCommand.addTarget { [weak self] event in
            guard let seekEvent = event as? MPSeekCommandEvent else { return .commandFailed }
            if seekEvent.type == .beginSeeking {
                self?.skipBackward(seconds: 15)
            }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: posEvent.positionTime)
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard let ep = currentEpisode else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: ep.episodeTitle,
            MPMediaItemPropertyArtist: ep.podcastTitle,
            MPMediaItemPropertyPlaybackDuration: duration > 0 ? duration : (Double(ep.durationSecs ?? 0)),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0
        ]

        if let artUrlStr = ep.podcastArtworkUrl {
            let cacheKey = NSString(string: artUrlStr)
            if let cached = artworkImageCache.object(forKey: cacheKey) {
                let artwork = MPMediaItemArtwork(boundsSize: cached.size) { _ in cached }
                info[MPMediaItemPropertyArtwork] = artwork
            } else if let url = URL(string: artUrlStr) {
                Task.detached(priority: .utility) { [weak self] in
                    guard let (data, _) = try? await URLSession.shared.data(from: url),
                          let rawImg = UIImage(data: data) else { return }
                    let targetSize = CGSize(width: 512, height: 512)
                    let renderer = UIGraphicsImageRenderer(size: targetSize)
                    let img = renderer.image { _ in
                        rawImg.draw(in: CGRect(origin: .zero, size: targetSize))
                    }
                    await MainActor.run { [weak self] in
                        guard let self = self else { return }
                        self.artworkImageCache.setObject(img, forKey: NSString(string: artUrlStr))
                        let artwork = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
                        var current = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                        current[MPMediaItemPropertyArtwork] = artwork
                        MPNowPlayingInfoCenter.default().nowPlayingInfo = current
                    }
                }
            }
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func updateNowPlayingPlaybackState() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? Double(playbackRate) : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
