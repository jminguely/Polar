import SwiftUI
import SwiftData

public struct ContentView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var selectedTab: TabItem = .inbox
    @State private var showFullPlayer: Bool = false
    @State private var showSettingsSheet: Bool = false

    @Bindable var audioManager = AudioManager.shared
    @Bindable var syncManager = SyncManager.shared

    public enum TabItem: Int {
        case inbox = 0
        case library = 1
        case queue = 2
        case journal = 3
        case search = 4
    }

    public init() {}

    public var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                InboxView(onOpenQueue: {
                    selectedTab = .queue
                })
                    .tabItem {
                        Label("Inbox", systemImage: "tray.fill")
                    }
                    .tag(TabItem.inbox)

                LibraryView()
                    .tabItem {
                        Label("Library", systemImage: "square.grid.2x2.fill")
                    }
                    .tag(TabItem.library)

                QueueView()
                    .tabItem {
                        Label("Queue", systemImage: "list.bullet.rectangle.portrait.fill")
                    }
                    .tag(TabItem.queue)

                JournalView()
                    .tabItem {
                        Label("Journal", systemImage: "book.pages.fill")
                    }
                    .tag(TabItem.journal)

                SearchView()
                    .tabItem {
                        Label("Discover", systemImage: "magnifyingglass")
                    }
                    .tag(TabItem.search)
            }
            .tint(HelvetTheme.inkPrimary)

            // Floating Mini Player above TabBar
            VStack {
                Spacer()
                #if targetEnvironment(macCatalyst)
                MiniPlayerBar(showFullPlayer: $showFullPlayer)
                    .frame(maxWidth: 680)
                    .padding(.bottom, 16)
                #else
                MiniPlayerBar(showFullPlayer: $showFullPlayer)
                    .padding(.bottom, 50) // float above native tab bar
                #endif
            }
            .ignoresSafeArea(.keyboard)
        }
        .fullScreenCover(isPresented: $showFullPlayer) {
            NowPlayingView()
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsView()
        }
        #if targetEnvironment(macCatalyst)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("PolarOpenSettings"))) { _ in
            showSettingsSheet = true
        }
        #endif
        .onOpenURL { url in
            if url.scheme == "polar" {
                switch url.host {
                case "player":
                    if url.path == "/toggle" {
                        audioManager.togglePlayPause()
                    } else if url.path == "/forward" {
                        audioManager.skipForward(seconds: 30)
                    } else if url.path == "/backward" {
                        audioManager.skipBackward(seconds: 15)
                    } else if url.path == "/open" {
                        showFullPlayer = true
                    }
                default:
                    break
                }
            }
        }
        .onAppear {
            setupAudioFinishedHook()
            if APIClient.shared.apiKey.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    showSettingsSheet = true
                }
            }
            Task(priority: .utility) { @MainActor in
                await syncManager.sync(modelContext: modelContext)
                await PlaylistManager.shared.syncPlaylists(modelContext: modelContext)
            }
        }
    }

    private func setupAudioFinishedHook() {
        audioManager.onEpisodeFinished = { [self] finishedEpisode, timeListened, shouldAutoAdvance in
            let currentSource = audioManager.playbackSource

            SyncManager.shared.recordPlaybackFinished(
                episode: finishedEpisode,
                timeListened: timeListened,
                completionType: "finished",
                modelContext: modelContext
            )

            guard shouldAutoAdvance else { return }

            switch currentSource {
            case .playlist:
                PlaylistManager.shared.handleEpisodeFinished(
                    episodeGuid: finishedEpisode.episodeGuid,
                    modelContext: modelContext
                )
            case .podcastFlow(let podcastId):
                advanceToNextInPodcastFlow(podcastId: podcastId, after: finishedEpisode.episodeGuid)
            case .queue, .standalone:
                QueueManager.shared.advanceToNext(after: finishedEpisode.episodeGuid, modelContext: modelContext)
            }
        }

        audioManager.onEpisodeSkippedWhileActive = { [self] skippedEpisode, previousSource in
            switch previousSource {
            case .playlist:
                PlaylistManager.shared.handleEpisodeFinished(
                    episodeGuid: skippedEpisode.episodeGuid,
                    modelContext: modelContext
                )
            case .podcastFlow(let podcastId):
                advanceToNextInPodcastFlow(podcastId: podcastId, after: skippedEpisode.episodeGuid)
            case .queue:
                QueueManager.shared.advanceToNext(after: skippedEpisode.episodeGuid, modelContext: modelContext)
            case .standalone:
                break
            }
        }

        audioManager.onProgressUpdate = { [self] episode, currentTime in
            if case .playlist = audioManager.playbackSource {
                PlaylistManager.shared.recordPlaybackProgress(
                    episodeGuid: episode.episodeGuid,
                    positionSecs: currentTime,
                    modelContext: modelContext
                )
            }

            let secs = Int(currentTime)
            guard secs > 5 else { return }
            let dur = audioManager.duration > 0 ? Int(audioManager.duration) : episode.durationSecs
            let now = Date()

            Task(priority: .utility) { @MainActor in
                let resolvedPodId = await QueueManager.shared.ensurePodcastId(
                    podcastId: episode.podcastId,
                    feedUrl: episode.feedUrl,
                    title: episode.podcastTitle,
                    artworkUrl: episode.podcastArtworkUrl,
                    modelContext: modelContext
                )
                guard resolvedPodId > 0 else { return }
                if resolvedPodId != episode.podcastId {
                    audioManager.updateCurrentEpisodePodcastId(resolvedPodId)
                }
                do {
                    try await APIClient.shared.updateEpisodeProgress(
                        podcastId: resolvedPodId,
                        episodeGuid: episode.episodeGuid,
                        progressSecs: secs,
                        durationSecs: dur,
                        updatedAt: now
                    )
                    audioManager.markProgressSynced(for: [episode.episodeGuid])
                } catch {
                    // Will be pushed on next SyncManager.sync()
                }
            }
        }
    }

    @MainActor
    private func advanceToNextInPodcastFlow(podcastId: Int, after finishedGuid: String) {
        let targetPodId = podcastId
        var podDesc = FetchDescriptor<PodcastItem>(predicate: #Predicate { $0.id == targetPodId })
        podDesc.fetchLimit = 1
        guard let pod = try? modelContext.fetch(podDesc).first,
              let cachedEpisodes = EpisodeCacheManager.shared.getCachedEpisodes(for: podcastId, allowDiskRead: true),
              !cachedEpisodes.isEmpty else {
            return
        }

        let journal = (try? modelContext.fetch(FetchDescriptor<JournalEntryItem>())) ?? []
        let finishedGuids = Set(
            journal
                .filter { $0.isSkipped || $0.completionType == "finished" || $0.completionType == "skipped" }
                .map(\.episodeGuid)
        )

        guard let nextEp = FlowHelper.nextEpisodeAfter(
            finishedGuid: finishedGuid,
            episodes: cachedEpisodes,
            syncOrder: pod.syncOrder,
            finishedGuids: finishedGuids,
            progressMap: audioManager.episodeProgressMap
        ), let enc = nextEp.enclosure_url, !enc.isEmpty else {
            return
        }

        let playable = PlayableEpisode(
            podcastId: pod.id,
            podcastTitle: pod.title,
            podcastArtworkUrl: pod.artworkUrl,
            episodeGuid: nextEp.guid,
            episodeTitle: nextEp.title,
            enclosureUrl: enc,
            durationSecs: nextEp.durationSecs,
            feedUrl: pod.feedUrl,
            episodeLink: nextEp.link
        )
        audioManager.play(episode: playable, startAt: -1, source: .podcastFlow(podcastId: pod.id))
    }
}
