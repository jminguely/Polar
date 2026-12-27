import SwiftUI
import SwiftData
import CoreData

public struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @Query(filter: #Predicate<NewEpisodeItem> { !$0.isDismissed }) private var inboxItems: [NewEpisodeItem]
    @Query(filter: #Predicate<PodcastItem> { $0.isSubscribed }) private var subscribedPodcasts: [PodcastItem]
    @Query(sort: \QueueEpisodeItem.position) private var queueItems: [QueueEpisodeItem]
    @Query private var journalEntries: [JournalEntryItem]
    @Query(sort: \PlaylistItem.updatedAt, order: .reverse) private var playlists: [PlaylistItem]
    @Query private var allPlaylistEpisodes: [PlaylistEpisodeItem]

    @State private var selectedTab: TabItem
    @State private var selectedPlaylistId: String? = nil
    @State private var showFullPlayer: Bool = false
    @State private var showSettingsSheet: Bool = false

    @Bindable var audioManager = AudioManager.shared
    @Bindable var syncManager = SyncManager.shared

    public enum TabItem: Int, Hashable {
        case inbox = 0
        case library = 1
        case queue = 2
        case journal = 3
        case search = 4
        case settings = 5
    }

    public init(initialTab: TabItem = .inbox) {
        self._selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        Group {
            #if targetEnvironment(macCatalyst)
            macShell
            #else
            iosShell
            #endif
        }
        .tint(HelvetTheme.inkPrimary)
        #if DEBUG
        .preferredColorScheme(HelvetQALaunchConfig.current.forcedColorScheme)
        #endif
        .fullScreenCover(isPresented: $showFullPlayer) {
            NowPlayingView()
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsView()
        }
        #if targetEnvironment(macCatalyst)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("PolarOpenSettings"))) { _ in
            selectedPlaylistId = nil
            selectedTab = .settings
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
        .onContinueUserActivity(PlaybackSyncManager.handoffActivityType) { activity in
            PlaybackSyncManager.shared.handleUserActivity(activity, modelContext: modelContext)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange)) { _ in
            #if DEBUG
            if HelvetQALaunchConfig.current.isActive {
                return
            }
            #endif
            Task { @MainActor in
                CloudKitDeduplicator.deduplicateAll(in: modelContext)
                SyncManager.shared.reconcileProgress(modelContext: modelContext)
            }
        }
        .onAppear {
            setupAudioFinishedHook()
            #if DEBUG
            if HelvetQALaunchConfig.current.isActive {
                return
            }
            #endif
            CloudKitDeduplicator.deduplicateAll(in: modelContext)
            SyncManager.shared.reconcileProgress(modelContext: modelContext)
            Task(priority: .utility) { @MainActor in
                await syncManager.sync(modelContext: modelContext)
            }
            PlaybackSyncManager.shared.start()
        }
        .onChange(of: scenePhase) { _, newPhase in
            #if DEBUG
            if HelvetQALaunchConfig.current.isActive {
                return
            }
            #endif
            switch newPhase {
            case .active:
                CloudKitDeduplicator.deduplicateAll(in: modelContext)
                SyncManager.shared.reconcileProgress(modelContext: modelContext)
                PlaybackSyncManager.shared.start()
                Task(priority: .utility) { @MainActor in
                    await syncManager.sync(modelContext: modelContext, force: false)
                }
            case .background:
                PlaybackSyncManager.shared.pauseForegroundStreaming()
                PolarApp.scheduleBackgroundFeedRefresh()
            default:
                break
            }
        }
    }

    // MARK: - iOS / iPadOS Root Shell (5-Tab TabView + Floating MiniPlayer)

    #if !targetEnvironment(macCatalyst)
    private var iosShell: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                InboxView(onOpenQueue: {
                    selectedTab = .queue
                })
                .tabItem {
                    Label("Inbox", systemImage: "tray.fill")
                        .accessibilityIdentifier("helvet.tab.inbox")
                }
                .tag(TabItem.inbox)

                LibraryView()
                    .tabItem {
                        Label("Library", systemImage: "square.grid.2x2.fill")
                            .accessibilityIdentifier("helvet.tab.library")
                    }
                    .tag(TabItem.library)

                QueueView()
                    .tabItem {
                        Label("Queue", systemImage: "list.bullet.rectangle.portrait.fill")
                            .accessibilityIdentifier("helvet.tab.queue")
                    }
                    .tag(TabItem.queue)

                JournalView()
                    .tabItem {
                        Label("Journal", systemImage: "book.pages.fill")
                            .accessibilityIdentifier("helvet.tab.journal")
                    }
                    .tag(TabItem.journal)

                SearchView()
                    .tabItem {
                        Label("Discover", systemImage: "magnifyingglass")
                            .accessibilityIdentifier("helvet.tab.discover")
                    }
                    .tag(TabItem.search)
            }
            .tint(HelvetTheme.inkPrimary)

            VStack {
                Spacer()
                MiniPlayerBar(showFullPlayer: $showFullPlayer)
                    .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 660 : .infinity)
                    .padding(.bottom, UIDevice.current.userInterfaceIdiom == .pad ? 12 : 56)
            }
            .ignoresSafeArea(.keyboard)
        }
    }
    #endif

    // MARK: - macOS Catalyst Shell (Helvet 2.0 Solid 224pt Monochrome Rail, Empty Categories Hidden)

    #if targetEnvironment(macCatalyst)
    private var macShell: some View {
        HStack(spacing: 0) {
            macRail
                .frame(width: HelvetTheme.railWidth)

            VStack(spacing: 0) {
                macWorkspace
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(HelvetTheme.canvas)

                MiniPlayerBar(showFullPlayer: $showFullPlayer, style: .docked)
            }
            .background(HelvetTheme.canvas)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HelvetTheme.canvas)
    }

    private var macRail: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                PolarBrandMark(size: 22, showAccentCore: true)
                Text("Polar")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    railRow(
                        title: "What's New",
                        symbol: "tray",
                        count: inboxItems.count,
                        isSelected: selectedPlaylistId == nil && selectedTab == .inbox,
                        id: "helvet.rail.inbox"
                    ) {
                        selectedPlaylistId = nil
                        selectedTab = .inbox
                    }

                    railRow(
                        title: "Library",
                        symbol: "square.grid.2x2",
                        count: subscribedPodcasts.count,
                        isSelected: selectedPlaylistId == nil && selectedTab == .library,
                        id: "helvet.rail.library"
                    ) {
                        selectedPlaylistId = nil
                        selectedTab = .library
                    }

                    // Hide Queue & Journal rail categories when empty (unless currently active)
                    if !queueItems.isEmpty || (selectedPlaylistId == nil && selectedTab == .queue) {
                        railRow(
                            title: "Up Next",
                            symbol: "list.bullet.rectangle.portrait",
                            count: queueItems.count,
                            isSelected: selectedPlaylistId == nil && selectedTab == .queue,
                            id: "helvet.rail.queue"
                        ) {
                            selectedPlaylistId = nil
                            selectedTab = .queue
                        }
                    }

                    if !journalEntries.isEmpty || (selectedPlaylistId == nil && selectedTab == .journal) {
                        railRow(
                            title: "Journal",
                            symbol: "book.pages",
                            count: journalEntries.count,
                            isSelected: selectedPlaylistId == nil && selectedTab == .journal,
                            id: "helvet.rail.journal"
                        ) {
                            selectedPlaylistId = nil
                            selectedTab = .journal
                        }
                    }

                    railRow(
                        title: "Discover",
                        symbol: "magnifyingglass",
                        count: nil,
                        isSelected: selectedPlaylistId == nil && selectedTab == .search,
                        id: "helvet.rail.discover"
                    ) {
                        selectedPlaylistId = nil
                        selectedTab = .search
                    }

                    // Only show Playlists section in the macOS rail when non-empty
                    let populatedPlaylists = playlists.filter { pl in
                        allPlaylistEpisodes.contains(where: { $0.playlistId == pl.id }) || selectedPlaylistId == pl.id
                    }
                    if !populatedPlaylists.isEmpty {
                        Text("Playlists")
                            .font(.system(.caption, design: .rounded, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkTertiary)
                            .padding(.horizontal, 14)
                            .padding(.top, 20)
                            .padding(.bottom, 4)

                        ForEach(populatedPlaylists) { pl in
                            let epCount = allPlaylistEpisodes.filter { $0.playlistId == pl.id }.count
                            railRow(
                                title: pl.title,
                                symbol: "music.note.list",
                                count: epCount,
                                isSelected: selectedPlaylistId == pl.id,
                                id: "helvet.rail.playlist.\(pl.id)"
                            ) {
                                selectedPlaylistId = pl.id
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }

            Rectangle()
                .fill(HelvetTheme.hairline)
                .frame(height: HelvetTheme.hairlineWidth)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    MicroDot(syncManager.syncError == nil ? HelvetTheme.positive : HelvetTheme.critical)
                    Text(syncManager.isSyncing ? "Syncing…" : "Synced · \(subscribedPodcasts.count)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(HelvetTheme.inkSecondary)
                }
                .padding(.horizontal, 12)

                railRow(
                    title: "Settings",
                    symbol: "gearshape",
                    count: nil,
                    isSelected: selectedPlaylistId == nil && selectedTab == .settings,
                    id: "helvet.rail.settings"
                ) {
                    selectedPlaylistId = nil
                    selectedTab = .settings
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 18)
        }
        .background(HelvetTheme.rail)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(HelvetTheme.hairline)
                .frame(width: HelvetTheme.hairlineWidth)
        }
    }

    private func railRow(
        title: String,
        symbol: String,
        count: Int?,
        isSelected: Bool,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .symbolVariant(isSelected ? .fill : .none)
                    .font(.callout.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? HelvetTheme.inkPrimary : HelvetTheme.inkSecondary)
                    .frame(width: 20)

                Text(title)
                    .font(.system(.subheadline, design: .rounded, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? HelvetTheme.inkPrimary : HelvetTheme.inkSecondary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if let count, count > 0 {
                    Text("\(count)")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(HelvetTheme.inkTertiary)
                }

                if isSelected {
                    MicroDot(HelvetTheme.accent, size: HelvetTheme.railDotSize)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                isSelected ? HelvetTheme.selection : Color.clear,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private var macWorkspace: some View {
        if let playlistId = selectedPlaylistId,
           let playlist = playlists.first(where: { $0.id == playlistId }) {
            NavigationStack {
                PlaylistDetailView(playlist: playlist)
            }
        } else {
            switch selectedTab {
            case .inbox:
                InboxView(onOpenQueue: { selectedTab = .queue })
            case .library:
                LibraryView()
            case .queue:
                QueueView()
            case .journal:
                JournalView()
            case .search:
                SearchView()
            case .settings:
                SettingsView(showsDismissButton: false)
            }
        }
    }
    #endif

    // MARK: - Playback Hooks

    private func setupAudioFinishedHook() {
        audioManager.onPlaybackStateChanged = { force in
            Task { @MainActor in
                PlaybackSyncManager.shared.publishLocalState(force: force)
            }
        }

        audioManager.onPlaybackCleared = {
            Task { @MainActor in
                PlaybackSyncManager.shared.clearLocalSession()
            }
        }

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
            #if DEBUG
            if HelvetQALaunchConfig.current.isActive {
                return
            }
            #endif
            if case .playlist = audioManager.playbackSource {
                PlaylistManager.shared.recordPlaybackProgress(
                    episodeGuid: episode.episodeGuid,
                    positionSecs: currentTime,
                    modelContext: modelContext
                )
            }

            let secs = currentTime
            guard secs > 5 else { return }
            let dur = audioManager.duration > 0 ? audioManager.duration : episode.durationSecs.map(Double.init)

            Task(priority: .utility) { @MainActor in
                let resolvedPodId = await QueueManager.shared.ensurePodcastId(
                    podcastId: episode.podcastId,
                    feedUrl: episode.feedUrl,
                    title: episode.podcastTitle,
                    artworkUrl: episode.podcastArtworkUrl,
                    modelContext: modelContext
                )
                if resolvedPodId > 0 && resolvedPodId != episode.podcastId {
                    audioManager.updateCurrentEpisodePodcastId(resolvedPodId)
                }
                SyncManager.shared.saveProgressToCloud(
                    podcastId: resolvedPodId,
                    episodeGuid: episode.episodeGuid,
                    progressSecs: secs,
                    durationSecs: dur,
                    modelContext: modelContext
                )
                audioManager.markProgressSynced(for: [episode.episodeGuid])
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
