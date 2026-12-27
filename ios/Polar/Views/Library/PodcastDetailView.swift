import SwiftUI
import SwiftData

public struct PodcastDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    public let target: PodcastTarget

    @Query private var allPodcasts: [PodcastItem]
    @Query private var journalEntries: [JournalEntryItem]
    @Query(sort: \QueueEpisodeItem.position) private var queueItems: [QueueEpisodeItem]

    @Bindable var audioManager = AudioManager.shared
    @Bindable var downloadManager = DownloadManager.shared

    @State private var episodes: [APIEpisode] = []
    @State private var isLoading: Bool = true
    @State private var isOffline: Bool = false
    @State private var filterMode: FilterMode
    @State private var syncOrder: String

    @State private var resolvedPodcastId: Int?
    @State private var resolvedFeedUrl: String
    @State private var resolvedTitle: String
    @State private var resolvedArtworkUrl: String?
    @State private var resolvedAuthor: String?
    @State private var resolvedDescription: String?
    @State private var isSubscribed: Bool
    @State private var listenedCount: Int

    @State private var isDescriptionExpanded: Bool = false
    @State private var selectedEpisode: APIEpisode?
    @State private var selectedEpisodeForPlaylist: APIEpisode? = nil
    @State private var shareTarget: ShareTarget? = nil
    @State private var errorMessage: String?
    @State private var showUnsubscribeConfirm: Bool = false
    @State private var isSubscribing: Bool = false
    @State private var isUnsubscribing: Bool = false

    // MARK: - Cached Derived State (recomputed on discrete changes, never per-row during scroll)
    @State private var cachedFinishedGuids: Set<String> = []
    @State private var cachedSkippedGuids: Set<String> = []
    @State private var cachedListenedGuids: Set<String> = []
    @State private var cachedQueuedGuids: Set<String> = []
    @State private var cachedDownloadedGuids: Set<String> = []
    @State private var cachedFlow: PodcastFlowResult = PodcastFlowResult(continueListening: [], upNext: [])
    @State private var cachedFilteredEpisodes: [APIEpisode] = []
    @State private var cachedFormattedDates: [String: String] = [:]
    @State private var cachedFormattedDurations: [String: String] = [:]

    private static let rowDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return df
    }()

    public enum FilterMode: String, CaseIterable {
        case flow = "Flow"
        case all = "All"
        case unplayed = "Unplayed"
        case played = "Listened"
        case skipped = "Skipped"
        case downloaded = "Downloaded"
    }

    public init(podcast: PodcastItem) {
        self.init(target: PodcastTarget(podcast: podcast))
    }

    public init(target: PodcastTarget) {
        self.target = target
        if let pid = target.podcastId, pid > 0 {
            _journalEntries = Query(filter: #Predicate<JournalEntryItem> { $0.podcastId == pid })
            _queueItems = Query(filter: #Predicate<QueueEpisodeItem> { $0.podcastId == pid }, sort: \QueueEpisodeItem.position)
        } else {
            _journalEntries = Query()
            _queueItems = Query(sort: \QueueEpisodeItem.position)
        }
        self._resolvedPodcastId = State(initialValue: target.podcastId)
        self._resolvedFeedUrl = State(initialValue: target.feedUrl ?? "")
        self._resolvedTitle = State(initialValue: target.title)
        self._resolvedArtworkUrl = State(initialValue: target.artworkUrl)
        self._resolvedAuthor = State(initialValue: target.author)
        self._resolvedDescription = State(initialValue: target.podcastDescription)
        self._isSubscribed = State(initialValue: target.isSubscribedHint)
        self._syncOrder = State(initialValue: target.syncOrderHint)
        self._listenedCount = State(initialValue: 0)
        self._filterMode = State(initialValue: target.isSubscribedHint ? .flow : .all)
    }

    private var matchingLocalPodcast: PodcastItem? {
        if let pid = resolvedPodcastId, pid > 0,
           let byId = allPodcasts.first(where: { $0.id == pid }) {
            return byId
        }
        let cleanFeed = resolvedFeedUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !cleanFeed.isEmpty {
            return allPodcasts.first(where: {
                $0.feedUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == cleanFeed
            })
        }
        return nil
    }

    private var currentTarget: PodcastTarget {
        PodcastTarget(
            podcastId: resolvedPodcastId,
            feedUrl: resolvedFeedUrl.isEmpty ? nil : resolvedFeedUrl,
            title: resolvedTitle,
            artworkUrl: resolvedArtworkUrl,
            author: resolvedAuthor,
            podcastDescription: resolvedDescription,
            isSubscribedHint: isSubscribed,
            syncOrderHint: syncOrder
        )
    }

    private var isAscendingOrder: Bool {
        syncOrder == "oldest_first"
    }

    /// Recomputes all Set indexes, Flow grouping, and filtered episode lists in a single O(N + M) pass.
    /// Eliminates O(N^2 * M) work and ICU DateFormatter allocations during fast scrolling.
    private func rebuildDerivedState(rebuildFormatting: Bool = false) {
        var finished = Set<String>()
        var skipped = Set<String>()
        var listened = Set<String>()
        finished.reserveCapacity(journalEntries.count)
        for entry in journalEntries {
            let isSkip = entry.isSkipped || entry.completionType == "skipped"
            let isFin = entry.completionType == "finished"
            if isSkip {
                skipped.insert(entry.episodeGuid)
                finished.insert(entry.episodeGuid)
            } else if isFin {
                listened.insert(entry.episodeGuid)
                finished.insert(entry.episodeGuid)
            }
        }

        let queued = Set(queueItems.map(\.episodeGuid))

        var downloaded = Set<String>()
        let dlManager = DownloadManager.shared
        for ep in episodes where dlManager.isDownloaded(guid: ep.guid) {
            downloaded.insert(ep.guid)
        }

        let flow = FlowHelper.computeFlow(
            episodes: episodes,
            syncOrder: syncOrder,
            finishedGuids: finished,
            progressMap: audioManager.episodeProgressMap,
            currentEpisodeGuid: audioManager.currentEpisode?.episodeGuid,
            currentEpisodeTime: 0
        )

        let filtered: [APIEpisode]
        switch filterMode {
        case .flow:
            filtered = flow.continueListening + flow.upNext
        case .all:
            filtered = isAscendingOrder ? Array(episodes.reversed()) : episodes
        case .unplayed:
            let base = episodes.filter { !$0.played && !$0.skipped && !finished.contains($0.guid) }
            filtered = isAscendingOrder ? Array(base.reversed()) : base
        case .played:
            let base = episodes.filter { ($0.played && !$0.skipped && !skipped.contains($0.guid)) || listened.contains($0.guid) }
            filtered = isAscendingOrder ? Array(base.reversed()) : base
        case .skipped:
            let base = episodes.filter { $0.skipped || skipped.contains($0.guid) }
            filtered = isAscendingOrder ? Array(base.reversed()) : base
        case .downloaded:
            let base = episodes.filter { downloaded.contains($0.guid) }
            filtered = isAscendingOrder ? Array(base.reversed()) : base
        }

        if rebuildFormatting || cachedFormattedDates.count < episodes.count {
            var dates = cachedFormattedDates
            var durations = cachedFormattedDurations
            dates.reserveCapacity(episodes.count)
            durations.reserveCapacity(episodes.count)
            for ep in episodes {
                if dates[ep.guid] == nil, let pub = ep.pub_date, let parsed = SyncManager.parseServerDate(pub) {
                    dates[ep.guid] = Self.rowDateFormatter.string(from: parsed)
                }
                if durations[ep.guid] == nil, let dur = ep.durationSecs {
                    durations[ep.guid] = formatTime(seconds: dur)
                }
            }
            cachedFormattedDates = dates
            cachedFormattedDurations = durations
        }

        cachedFinishedGuids = finished
        cachedSkippedGuids = skipped
        cachedListenedGuids = listened
        cachedQueuedGuids = queued
        cachedDownloadedGuids = downloaded
        cachedFlow = flow
        cachedFilteredEpisodes = filtered
    }

    public var body: some View {
        ZStack {
            BrandTheme.bgPrimary.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 18) {
                    // Header Card
                    headerSection

                    // Horizontal Typographic Filter Strip & Persisted Asc/Desc Toggle
                    HStack(spacing: 10) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 16) {
                                ForEach(FilterMode.allCases, id: \.self) { mode in
                                    let isSelected = filterMode == mode
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            filterMode = mode
                                        }
                                    } label: {
                                        VStack(spacing: 5) {
                                            HStack(spacing: 4) {
                                                Text(mode.rawValue)
                                                if mode == .downloaded {
                                                    let count = cachedDownloadedGuids.count
                                                    if count > 0 {
                                                        Text("\(count)")
                                                            .monospacedDigit()
                                                            .foregroundStyle(HelvetTheme.inkTertiary)
                                                    }
                                                }
                                            }
                                            .font(.system(.subheadline, design: .rounded, weight: isSelected ? .bold : .medium))
                                            .foregroundStyle(isSelected ? HelvetTheme.inkPrimary : HelvetTheme.inkSecondary)

                                            MicroDot(isSelected ? HelvetTheme.accent : .clear, size: 5)
                                        }
                                        .padding(.vertical, 2)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("helvet.podcast.filter.\(mode.rawValue.lowercased())")
                                }
                            }
                            .padding(.trailing, 14)
                        }
                        .mask(
                            HStack(spacing: 0) {
                                Color.black
                                LinearGradient(
                                    colors: [Color.black, Color.clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: 22)
                            }
                        )

                        // Unified Asc/Desc Order Toggle (persisted to podcast.sync_order)
                        Button {
                            toggleSyncOrder()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isAscendingOrder ? "arrow.up" : "arrow.down")
                                    .font(.caption2.weight(.bold))
                                Text(isAscendingOrder ? "Oldest" : "Newest")
                                    .font(.system(.caption, design: .rounded, weight: .semibold))
                            }
                            .foregroundStyle(HelvetTheme.inkPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(HelvetTheme.surface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("helvet.podcast.sortOrder")
                    }
                    .padding(.horizontal, 20)

                    // Episode Content (Flow View vs Filtered List)
                    if isLoading && episodes.isEmpty {
                        ProgressView()
                            .tint(HelvetTheme.accent)
                            .padding(.top, 40)
                    } else if let error = errorMessage, episodes.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 32))
                                .foregroundStyle(HelvetTheme.critical)
                            Text(error)
                                .font(.subheadline)
                                .foregroundStyle(HelvetTheme.inkSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                            Button("Retry") {
                                Task { await loadEpisodes() }
                            }
                            .buttonStyle(.polarSecondary)
                        }
                        .padding(.top, 36)
                    } else if filterMode == .flow {
                        flowViewSection
                    } else if cachedFilteredEpisodes.isEmpty {
                        Text("No episodes in this section")
                            .font(.subheadline)
                            .foregroundStyle(HelvetTheme.inkTertiary)
                            .padding(.top, 40)
                    } else {
                        let lastId = cachedFilteredEpisodes.last?.id
                        LazyVStack(spacing: 0) {
                            ForEach(cachedFilteredEpisodes) { ep in
                                episodeCardItem(ep, fromFlow: false, showSeparator: ep.id != lastId)
                            }
                        }
                        .padding(.bottom, 108)
                    }
                }
            }
        }
        .navigationTitle(resolvedTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 10) {
                    // Share Podcast Button
                    Button {
                        shareTarget = ShareTarget(
                            podcastId: resolvedPodcastId,
                            feedUrl: resolvedFeedUrl.isEmpty ? nil : resolvedFeedUrl,
                            podcastTitle: resolvedTitle,
                            artworkUrl: resolvedArtworkUrl
                        )
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                    }

                    Menu {
                        Button {
                            Task { await refreshFeed() }
                        } label: {
                            Label("Refresh Episodes", systemImage: "arrow.clockwise")
                        }

                        Button {
                            toggleSyncOrder()
                        } label: {
                            Label(
                                isAscendingOrder ? "Order: Oldest First" : "Order: Newest First",
                                systemImage: "arrow.up.arrow.down"
                            )
                        }

                        if isSubscribed {
                            Divider()
                            Button(role: .destructive) {
                                showUnsubscribeConfirm = true
                            } label: {
                                Label("Unsubscribe from Podcast", systemImage: "trash.fill")
                            }
                        }
                    } label: {
                        if isUnsubscribing {
                            ProgressView()
                                .tint(HelvetTheme.inkPrimary)
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "ellipsis.circle.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                        }
                    }
                }
            }
        }
        .alert("Unsubscribe from \(resolvedTitle)?", isPresented: $showUnsubscribeConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Unsubscribe", role: .destructive) {
                unsubscribe()
            }
        } message: {
            Text("This removes the podcast from your Subscriptions and Inbox while keeping your listening history intact.")
        }
        .sheet(item: $selectedEpisode) { ep in
            EpisodeDetailSheet(target: currentTarget, episode: ep)
        }
        .sheet(item: $selectedEpisodeForPlaylist) { ep in
            AddToPlaylistSheet(
                episodeGuid: ep.guid,
                episodeTitle: ep.title,
                podcastId: resolvedPodcastId,
                podcastTitle: resolvedTitle,
                podcastArtworkUrl: resolvedArtworkUrl,
                feedUrl: resolvedFeedUrl.isEmpty ? nil : resolvedFeedUrl,
                enclosureUrl: ep.enclosure_url,
                durationSecs: ep.duration_secs
            )
        }
        .sheet(item: $shareTarget) { target in
            ShareLinksSheet(target: target)
        }
        .task {
            syncLocalMetadata()
            if let pid = resolvedPodcastId, pid > 0 {
                _ = await EpisodeCacheManager.shared.preloadFromDisk(for: [pid])
                if let cached = EpisodeCacheManager.shared.getCachedEpisodes(for: pid, allowDiskRead: false),
                   !cached.isEmpty {
                    episodes = cached
                    isLoading = false
                    rebuildDerivedState(rebuildFormatting: true)
                }
            }
            await loadEpisodes()
        }
        .onChange(of: filterMode) { _, _ in rebuildDerivedState() }
        .onChange(of: syncOrder) { _, _ in rebuildDerivedState() }
        .onChange(of: journalEntries.count) { _, _ in rebuildDerivedState() }
        .onChange(of: queueItems.count) { _, _ in rebuildDerivedState() }
        .onChange(of: downloadManager.downloadedFileNames.count) { _, _ in rebuildDerivedState() }
        .onChange(of: audioManager.episodeProgressMap.count) { _, _ in rebuildDerivedState() }
        .onChange(of: audioManager.currentEpisode?.episodeGuid) { _, _ in rebuildDerivedState() }
    }

    // MARK: - Header Section

    private var headerSection: some View {
        VStack(spacing: 14) {
            AsyncArtworkView(urlString: resolvedArtworkUrl, size: 140, cornerRadius: 24)

            VStack(spacing: 6) {
                Text(resolvedTitle)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)

                if let author = resolvedAuthor, !author.isEmpty {
                    Text(author)
                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                        .foregroundStyle(HelvetTheme.inkSecondary)
                        .lineLimit(1)
                }

                HStack(spacing: 10) {
                    Text("\(episodes.count) episodes")
                        .monospacedDigit()
                    if listenedCount > 0 || isSubscribed {
                        Text("·")
                        Text("\(listenedCount) listened")
                            .monospacedDigit()
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(HelvetTheme.inkTertiary)

                if isOffline {
                    HelvetStatusPill("Offline · Cached", kind: .warning)
                        .padding(.top, 2)
                }
            }

            // Prominent Subscribe CTA when browsing an unsubscribed podcast
            if !isSubscribed {
                Button {
                    subscribe()
                } label: {
                    HStack(spacing: 8) {
                        if isSubscribing {
                            ProgressView()
                                .tint(HelvetTheme.accentOnFill)
                                .scaleEffect(0.85)
                        } else {
                            Image(systemName: "plus.circle.fill")
                                .font(.callout.weight(.semibold))
                        }
                        Text(isSubscribing ? "Subscribing…" : "Subscribe")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.polarPrimary)
                .disabled(isSubscribing || resolvedFeedUrl.isEmpty)
                .padding(.horizontal, 24)
            }

            // Optional expandable description when available
            if let desc = resolvedDescription, !desc.isEmpty {
                let cleaned = cleanHTML(desc)
                if !cleaned.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(cleaned)
                            .font(.subheadline)
                            .foregroundStyle(HelvetTheme.inkSecondary)
                            .lineLimit(isDescriptionExpanded ? nil : 3)
                            .multilineTextAlignment(.leading)

                        if cleaned.count > 140 {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isDescriptionExpanded.toggle()
                                }
                            } label: {
                                Text(isDescriptionExpanded ? "Show Less" : "Read More")
                                    .font(.system(.caption, design: .rounded, weight: .semibold))
                                    .foregroundStyle(HelvetTheme.accent)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .polarCard(cornerRadius: HelvetTheme.radiusCard)
                    .padding(.horizontal, 20)
                }
            }
        }
        .padding(.top, 12)
    }

    // MARK: - Flow View Section

    private var flowViewSection: some View {
        let flow = cachedFlow
        let lastUpNextId = flow.upNext.last?.id
        return VStack(alignment: .leading, spacing: 22) {
            if flow.isEmpty {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(HelvetTheme.surface)
                            .frame(width: 72, height: 72)
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(HelvetTheme.positive)
                    }
                    Text("All Caught Up")
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .foregroundStyle(HelvetTheme.inkPrimary)
                    Text("You've listened to or skipped every episode of this podcast.")
                        .font(.subheadline)
                        .foregroundStyle(HelvetTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
            } else {
                // 1. Continue Listening (In-progress episodes, most recently played first)
                if !flow.continueListening.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Continue Listening")
                            .font(.system(.headline, design: .rounded, weight: .bold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                            .padding(.horizontal, 20)

                        VStack(spacing: 12) {
                            ForEach(Array(flow.continueListening.enumerated()), id: \.element.id) { index, ep in
                                flowResumeCard(ep)
                                    .accessibilityIdentifier(index == 0 ? "helvet.podcast.episode.0" : "helvet.podcast.episode.\(index)")
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }

                // 2. Up Next (episodes following the resumable episode in asc/desc order)
                if !flow.upNext.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Up Next")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .foregroundStyle(HelvetTheme.inkPrimary)

                            Text(isAscendingOrder ? "Oldest first" : "Newest first")
                                .font(.caption)
                                .foregroundStyle(HelvetTheme.inkTertiary)

                            Spacer()

                            Text("\(flow.upNext.count) left")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(HelvetTheme.inkTertiary)
                        }
                        .padding(.horizontal, 20)

                        LazyVStack(spacing: 0) {
                            ForEach(flow.upNext) { ep in
                                episodeCardItem(ep, fromFlow: true, showSeparator: ep.id != lastUpNextId)
                            }
                        }
                    }
                }
            }
        }
        .padding(.bottom, 108)
    }

    private func flowResumeCard(_ ep: APIEpisode) -> some View {
        let isCurrent = audioManager.currentEpisode?.episodeGuid == ep.guid
        let savedProgress = effectiveProgress(for: ep)
        let totalDur = Double(ep.durationSecs ?? 0)
        let remainingSecs = totalDur > 0 ? max(0, Int(totalDur - savedProgress)) : nil

        return Button {
            selectedEpisode = ep
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(ep.title)
                            .font(.system(.body, design: .rounded, weight: .bold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 6) {
                            MicroDot(HelvetTheme.accent, size: 6)
                            Text(isCurrent && audioManager.isPlaying ? "Playing" : "Resume \(formatTime(seconds: Int(savedProgress)))")
                                .font(.system(.caption, design: .rounded, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(HelvetTheme.accent)

                            if let rem = remainingSecs {
                                Text("·")
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                                Text("\(formatTime(seconds: rem)) left")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.inkSecondary)
                            }
                        }
                    }

                    Spacer()

                    Button {
                        if isCurrent && audioManager.isPlaying {
                            audioManager.pause()
                        } else {
                            playEpisode(ep, startAt: -1, fromFlow: true)
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(HelvetTheme.accentFill)
                                .frame(width: 44, height: 44)
                            Image(systemName: isCurrent && audioManager.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(HelvetTheme.accentOnFill)
                                .offset(x: isCurrent && audioManager.isPlaying ? 0 : 1)
                        }
                    }
                    .buttonStyle(.plain)
                }

                if totalDur > 0 {
                    let pct = min(1.0, max(0.0, savedProgress / totalDur))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(HelvetTheme.surfaceSubtle)
                            Capsule().fill(HelvetTheme.accent).frame(width: geo.size.width * CGFloat(pct))
                        }
                    }
                    .frame(height: 4)
                }
            }
            .padding(16)
            .polarCard(cornerRadius: HelvetTheme.radiusCard)
        }
        .buttonStyle(.plain)
        .contextMenu {
            episodeContextMenu(ep, fromFlow: true)
        }
    }

    // MARK: - Episode Row & Actions

    private func episodeCardItem(_ ep: APIEpisode, fromFlow: Bool, showSeparator: Bool) -> some View {
        let epIsSkipped = ep.skipped || cachedSkippedGuids.contains(ep.guid)
        let epIsPlayed = (ep.played && !epIsSkipped) || cachedListenedGuids.contains(ep.guid)
        let isDone = epIsPlayed || epIsSkipped || cachedFinishedGuids.contains(ep.guid)
        let isQueued = cachedQueuedGuids.contains(ep.guid)
        let isDownloaded = cachedDownloadedGuids.contains(ep.guid)
        let isCurrent = audioManager.currentEpisode?.episodeGuid == ep.guid
        let isPlaying = isCurrent && audioManager.isPlaying
        let savedProgress = effectiveProgress(for: ep)

        return Button {
            selectedEpisode = ep
        } label: {
            PodcastEpisodeRowView(
                guid: ep.guid,
                title: ep.title,
                formattedDate: cachedFormattedDates[ep.guid],
                formattedDuration: cachedFormattedDurations[ep.guid],
                durationSecs: ep.durationSecs,
                savedProgress: savedProgress,
                isPlayed: epIsPlayed,
                isSkipped: epIsSkipped,
                isDone: isDone,
                isQueued: isQueued,
                isDownloaded: isDownloaded,
                isCurrent: isCurrent,
                isPlaying: isPlaying,
                showSeparator: showSeparator,
                onDownloadTap: { handleDownloadToggle(for: ep) },
                onPlayTap: {
                    if isPlaying {
                        audioManager.pause()
                    } else {
                        playEpisode(ep, startAt: -1, fromFlow: fromFlow)
                    }
                }
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            episodeContextMenu(ep, fromFlow: fromFlow)
        }
    }

    @ViewBuilder
    private func episodeContextMenu(_ ep: APIEpisode, fromFlow: Bool) -> some View {
        let isQueued = cachedQueuedGuids.contains(ep.guid)

        Button {
            playEpisode(ep, startAt: -1, fromFlow: fromFlow)
        } label: {
            Label("Play Now", systemImage: "play.fill")
        }

        Button {
            enqueueEpisode(ep, playNext: true)
        } label: {
            Label("Play Next", systemImage: "text.insert")
        }

        Button {
            if isQueued {
                QueueManager.shared.remove(episodeGuid: ep.guid, modelContext: modelContext)
            } else {
                enqueueEpisode(ep, playNext: false)
            }
        } label: {
            Label(isQueued ? "Remove from Queue" : "Add to Queue", systemImage: isQueued ? "minus.circle" : "text.badge.plus")
        }

        Button {
            selectedEpisodeForPlaylist = ep
        } label: {
            Label("Add to Playlist", systemImage: "music.note.list")
        }

        Button {
            shareTarget = ShareTarget(
                podcastId: resolvedPodcastId,
                feedUrl: resolvedFeedUrl.isEmpty ? nil : resolvedFeedUrl,
                podcastTitle: resolvedTitle,
                artworkUrl: resolvedArtworkUrl,
                episodeGuid: ep.guid,
                episodeTitle: ep.title,
                episodeLink: ep.link
            )
        } label: {
            Label("Share Episode", systemImage: "square.and.arrow.up")
        }

        Divider()

        let epIsSkipped = ep.skipped || cachedSkippedGuids.contains(ep.guid)
        let epIsPlayed = (ep.played && !epIsSkipped) || cachedListenedGuids.contains(ep.guid)

        Button {
            togglePlayed(ep)
        } label: {
            Label(epIsPlayed ? "Mark Unplayed" : "Mark Listened", systemImage: epIsPlayed ? "arrow.uturn.backward" : "checkmark.circle")
        }

        Button {
            toggleSkip(ep)
        } label: {
            Label(epIsSkipped ? "Unskip" : "Skip", systemImage: epIsSkipped ? "arrow.uturn.backward" : "slash.circle")
        }
    }

    private func effectiveProgress(for ep: APIEpisode) -> Double {
        if let local = audioManager.getSavedProgress(for: ep.guid), local > 0 {
            return local
        }
        return Double(ep.progressSecs)
    }

    // MARK: - Data Loading & Lazy Persistence

    private func syncLocalMetadata() {
        if let local = matchingLocalPodcast {
            resolvedPodcastId = local.id
            if !local.feedUrl.isEmpty { resolvedFeedUrl = local.feedUrl }
            if !local.title.isEmpty { resolvedTitle = local.title }
            if let art = local.artworkUrl { resolvedArtworkUrl = art }
            isSubscribed = local.isSubscribed
            syncOrder = local.syncOrder
            listenedCount = local.listenedCount
        }
    }

    private func loadEpisodes() async {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive, !episodes.isEmpty {
            isLoading = false
            isOffline = false
            return
        }
        #endif
        if episodes.isEmpty { isLoading = true }
        errorMessage = nil
        defer { isLoading = false }

        do {
            // Case 1: Known DB podcast ID
            if let pid = resolvedPodcastId, pid > 0 {
                if resolvedFeedUrl.isEmpty {
                    if let apiPod = try? await APIClient.shared.fetchPodcast(podcastId: pid) {
                        await MainActor.run {
                            resolvedFeedUrl = apiPod.feed_url
                            resolvedTitle = apiPod.title
                            resolvedArtworkUrl = apiPod.artwork_url ?? resolvedArtworkUrl
                            isSubscribed = apiPod.subscribed
                            syncOrder = apiPod.sync_order ?? syncOrder
                            listenedCount = apiPod.listened_count
                            QueueManager.shared.upsertLocalPodcast(apiPod, modelContext: modelContext)
                        }
                    }
                }
                let freshEpisodes = try await APIClient.shared.fetchPodcastEpisodes(podcastId: pid)
                await MainActor.run {
                    episodes = freshEpisodes
                    isOffline = false
                    EpisodeCacheManager.shared.saveEpisodes(freshEpisodes, for: pid)
                    mergeEpisodeProgressFromFeed(freshEpisodes, podcastId: pid)
                    rebuildDerivedState(rebuildFormatting: true)
                }
                return
            }

            // Case 2: Unsubscribed feed URL — read-only browse endpoint (no DB row created!)
            guard !resolvedFeedUrl.isEmpty else {
                await MainActor.run {
                    errorMessage = "Missing podcast feed URL."
                }
                return
            }

            let browse = try await APIClient.shared.browsePodcast(feedUrl: resolvedFeedUrl)
            await MainActor.run {
                if let pid = browse.podcast_id, pid > 0 {
                    resolvedPodcastId = pid
                    EpisodeCacheManager.shared.saveEpisodes(browse.episodes, for: pid)
                    mergeEpisodeProgressFromFeed(browse.episodes, podcastId: pid)
                }
                if !browse.title.isEmpty { resolvedTitle = browse.title }
                if let art = browse.artwork_url { resolvedArtworkUrl = art }
                if let auth = browse.author { resolvedAuthor = auth }
                if let desc = browse.description { resolvedDescription = desc }
                isSubscribed = browse.subscribed
                syncOrder = browse.sync_order
                listenedCount = browse.listened_count
                episodes = browse.episodes
                isOffline = false
                rebuildDerivedState(rebuildFormatting: true)
            }
        } catch {
            print("Failed to load podcast episodes: \(error)")
            await MainActor.run {
                if !episodes.isEmpty {
                    isOffline = true
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    @MainActor
    private func mergeEpisodeProgressFromFeed(_ eps: [APIEpisode], podcastId: Int) {
        let remoteProgress = eps.compactMap { ep -> APIEpisodeProgress? in
            guard ep.progressSecs > 10, !ep.played, !ep.skipped else { return nil }
            return APIEpisodeProgress(
                podcast_id: podcastId,
                episode_guid: ep.guid,
                progress_secs: ep.progressSecs,
                duration_secs: ep.durationSecs,
                updated_at: ep.progress_updated_at
            )
        }
        if !remoteProgress.isEmpty {
            audioManager.mergeServerProgress(remoteProgress, finishedGuids: cachedFinishedGuids)
        }
    }

    @MainActor
    private func ensureBackendPodcast() async -> Int {
        if let pid = resolvedPodcastId, pid > 0 {
            return pid
        }
        let ensuredId = await QueueManager.shared.ensurePodcastId(
            podcastId: 0,
            feedUrl: resolvedFeedUrl,
            title: resolvedTitle,
            artworkUrl: resolvedArtworkUrl,
            modelContext: modelContext
        )
        if ensuredId > 0 {
            resolvedPodcastId = ensuredId
            if !episodes.isEmpty {
                EpisodeCacheManager.shared.saveEpisodes(episodes, for: ensuredId)
            }
        }
        return ensuredId
    }

    // MARK: - Playback & Episode Actions

    private func handleDownloadToggle(for ep: APIEpisode) {
        if downloadManager.isDownloaded(guid: ep.guid) {
            downloadManager.deleteDownload(guid: ep.guid)
        } else if let enc = ep.enclosure_url, !enc.isEmpty {
            downloadManager.startDownload(guid: ep.guid, urlString: enc)
        }
    }

    private func playEpisode(_ ep: APIEpisode, startAt: Double = -1, fromFlow: Bool) {
        guard let enc = ep.enclosure_url, !enc.isEmpty else { return }

        // Seed unified progress if server returned progress not yet cached locally
        if ep.progressSecs > 10, audioManager.getSavedProgressEntry(for: ep.guid) == nil {
            audioManager.saveSavedProgress(
                for: ep.guid,
                time: Double(ep.progressSecs),
                podcastId: resolvedPodcastId ?? 0,
                durationSecs: ep.durationSecs.map(Double.init),
                isSynced: true
            )
        }

        let podId = resolvedPodcastId ?? 0
        let playable = PlayableEpisode(
            podcastId: podId,
            podcastTitle: resolvedTitle,
            podcastArtworkUrl: resolvedArtworkUrl,
            episodeGuid: ep.guid,
            episodeTitle: ep.title,
            enclosureUrl: enc,
            durationSecs: ep.durationSecs,
            feedUrl: resolvedFeedUrl.isEmpty ? nil : resolvedFeedUrl,
            episodeLink: ep.link
        )
        let source: PlaybackSource = (fromFlow && podId > 0) ? .podcastFlow(podcastId: podId) : .standalone
        audioManager.play(episode: playable, startAt: startAt, source: source)

        // Lazily create subscribed=False DB record in background if browsing an unsubscribed show
        if podId <= 0 && !resolvedFeedUrl.isEmpty {
            Task { @MainActor in
                let newId = await ensureBackendPodcast()
                if newId > 0 {
                    audioManager.updateCurrentEpisodePodcastId(newId)
                    if fromFlow {
                        audioManager.playbackSource = .podcastFlow(podcastId: newId)
                    }
                }
            }
        }
    }

    private func enqueueEpisode(_ ep: APIEpisode, playNext: Bool) {
        guard let enc = ep.enclosure_url, !enc.isEmpty else { return }
        let playable = PlayableEpisode(
            podcastId: resolvedPodcastId ?? 0,
            podcastTitle: resolvedTitle,
            podcastArtworkUrl: resolvedArtworkUrl,
            episodeGuid: ep.guid,
            episodeTitle: ep.title,
            enclosureUrl: enc,
            durationSecs: ep.durationSecs,
            feedUrl: resolvedFeedUrl.isEmpty ? nil : resolvedFeedUrl,
            episodeLink: ep.link
        )
        QueueManager.shared.addToQueue(episode: playable, playNext: playNext, modelContext: modelContext)
    }

    private func togglePlayed(_ ep: APIEpisode) {
        let newPlayed = !ep.played
        if let idx = episodes.firstIndex(where: { $0.guid == ep.guid }) {
            let old = episodes[idx]
            episodes[idx] = APIEpisode(
                guid: old.guid,
                title: old.title,
                description: old.description,
                pub_date: old.pub_date,
                link: old.link,
                enclosure_url: old.enclosure_url,
                duration_secs: old.duration_secs,
                played: newPlayed,
                skipped: false,
                completion_type: newPlayed ? "finished" : nil,
                played_at: newPlayed ? SyncManager.formatISO8601(Date()) : nil,
                rating: old.rating,
                is_queued: false,
                progress_secs: 0,
                progress_updated_at: nil
            )
            if let pid = resolvedPodcastId, pid > 0 {
                EpisodeCacheManager.shared.saveEpisodes(episodes, for: pid)
            }
            rebuildDerivedState()
        }

        let playable = PlayableEpisode(
            podcastId: resolvedPodcastId ?? 0,
            podcastTitle: resolvedTitle,
            podcastArtworkUrl: resolvedArtworkUrl,
            episodeGuid: ep.guid,
            episodeTitle: ep.title,
            enclosureUrl: ep.enclosure_url ?? "",
            durationSecs: ep.durationSecs,
            feedUrl: resolvedFeedUrl.isEmpty ? nil : resolvedFeedUrl,
            episodeLink: ep.link
        )

        if newPlayed {
            audioManager.clearSavedProgress(for: ep.guid)
            SyncManager.shared.recordPlaybackFinished(
                episode: playable,
                timeListened: Double(ep.durationSecs ?? 0),
                completionType: "finished",
                modelContext: modelContext
            )
        } else {
            let epGuid = ep.guid
            let jDesc = FetchDescriptor<JournalEntryItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
            if let entries = try? modelContext.fetch(jDesc) {
                let ids = entries.map(\.id)
                for item in entries { modelContext.delete(item) }
                try? modelContext.save()
                Task {
                    for id in ids where id < 100_000 {
                        try? await APIClient.shared.performVoid(endpoint: "/journal/\(id)", method: "DELETE")
                    }
                }
            }
        }
    }

    private func toggleSkip(_ ep: APIEpisode) {
        let currentlySkipped = ep.skipped || cachedSkippedGuids.contains(ep.guid)
        let newSkipped = !currentlySkipped
        if let idx = episodes.firstIndex(where: { $0.guid == ep.guid }) {
            let old = episodes[idx]
            episodes[idx] = APIEpisode(
                guid: old.guid,
                title: old.title,
                description: old.description,
                pub_date: old.pub_date,
                link: old.link,
                enclosure_url: old.enclosure_url,
                duration_secs: old.duration_secs,
                played: old.played && !newSkipped,
                skipped: newSkipped,
                completion_type: newSkipped ? "skipped" : (old.completion_type == "skipped" ? nil : old.completion_type),
                played_at: newSkipped ? SyncManager.formatISO8601(Date()) : nil,
                rating: old.rating,
                is_queued: newSkipped ? false : old.is_queued,
                progress_secs: newSkipped ? 0 : old.progress_secs,
                progress_updated_at: newSkipped ? nil : old.progress_updated_at
            )
            if let pid = resolvedPodcastId, pid > 0 {
                EpisodeCacheManager.shared.saveEpisodes(episodes, for: pid)
            }
            rebuildDerivedState()
        }

        if newSkipped {
            let playable = PlayableEpisode(
                podcastId: resolvedPodcastId ?? 0,
                podcastTitle: resolvedTitle,
                podcastArtworkUrl: resolvedArtworkUrl,
                episodeGuid: ep.guid,
                episodeTitle: ep.title,
                enclosureUrl: ep.enclosure_url ?? "",
                durationSecs: ep.durationSecs,
                feedUrl: resolvedFeedUrl.isEmpty ? nil : resolvedFeedUrl,
                episodeLink: ep.link
            )
            SyncManager.shared.skipEpisode(episode: playable, modelContext: modelContext)
        } else {
            SyncManager.shared.unskipEpisode(
                podcastId: resolvedPodcastId,
                feedUrl: resolvedFeedUrl.isEmpty ? nil : resolvedFeedUrl,
                podcastTitle: resolvedTitle,
                podcastArtworkUrl: resolvedArtworkUrl,
                episodeGuid: ep.guid,
                modelContext: modelContext
            )
        }
    }

    private func subscribe() {
        guard !resolvedFeedUrl.isEmpty else { return }
        isSubscribing = true
        Task {
            do {
                let p = try await APIClient.shared.subscribePodcast(
                    feedUrl: resolvedFeedUrl,
                    title: resolvedTitle,
                    artworkUrl: resolvedArtworkUrl
                )
                await MainActor.run {
                    resolvedPodcastId = p.id
                    isSubscribed = true
                    syncOrder = p.sync_order ?? syncOrder
                    listenedCount = p.listened_count
                    QueueManager.shared.upsertLocalPodcast(p, modelContext: modelContext)
                    if !episodes.isEmpty {
                        EpisodeCacheManager.shared.saveEpisodes(episodes, for: p.id)
                    }
                    isSubscribing = false
                    let generator = UINotificationFeedbackGenerator()
                    generator.notificationOccurred(.success)
                }
                await SyncManager.shared.sync(modelContext: modelContext, force: true)
            } catch {
                await MainActor.run {
                    isSubscribing = false
                    errorMessage = "Failed to subscribe: \(error.localizedDescription)"
                }
            }
        }
    }

    private func unsubscribe() {
        guard let pid = resolvedPodcastId, pid > 0 else { return }
        isUnsubscribing = true
        Task {
            _ = try? await APIClient.shared.unsubscribePodcast(podcastId: pid)
            await MainActor.run {
                if let local = matchingLocalPodcast {
                    local.isSubscribed = false
                    try? modelContext.save()
                }
                isSubscribed = false
                isUnsubscribing = false
                let generator = UINotificationFeedbackGenerator()
                generator.notificationOccurred(.success)
                dismiss()
            }
            await SyncManager.shared.sync(modelContext: modelContext, force: true)
        }
    }

    private func toggleSyncOrder() {
        let newOrder = (syncOrder == "oldest_first") ? "newest_first" : "oldest_first"
        withAnimation(.easeInOut(duration: 0.2)) {
            syncOrder = newOrder
        }
        if let local = matchingLocalPodcast {
            local.syncOrder = newOrder
            try? modelContext.save()
        }
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()

        if let pid = resolvedPodcastId, pid > 0 {
            Task {
                _ = try? await APIClient.shared.updatePodcastSyncOrder(podcastId: pid, syncOrder: newOrder)
            }
        }
    }

    private func refreshFeed() async {
        isLoading = true
        await loadEpisodes()
    }
}

// MARK: - Lightweight Scrolling Row & Isolated Download Button

private struct PodcastEpisodeRowView: View {
    let guid: String
    let title: String
    let formattedDate: String?
    let formattedDuration: String?
    let durationSecs: Int?
    let savedProgress: Double
    let isPlayed: Bool
    let isSkipped: Bool
    let isDone: Bool
    let isQueued: Bool
    let isDownloaded: Bool
    let isCurrent: Bool
    let isPlaying: Bool
    let showSeparator: Bool
    let onDownloadTap: () -> Void
    let onPlayTap: () -> Void

    var body: some View {
        let hasResumeProgress = savedProgress > 10 && !isDone

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(isDone ? HelvetTheme.inkTertiary : HelvetTheme.inkPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        if let formattedDate {
                            Text(formattedDate)
                                .monospacedDigit()
                        }

                        if let formattedDuration {
                            if formattedDate != nil {
                                Text("·")
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                            }
                            Text(formattedDuration)
                                .monospacedDigit()
                        }

                        if isPlayed {
                            Text("·").foregroundStyle(HelvetTheme.inkTertiary)
                            HStack(spacing: 4) {
                                MicroDot(HelvetTheme.positive, size: 5)
                                Text("Played")
                                    .foregroundStyle(HelvetTheme.positive)
                            }
                        } else if isSkipped {
                            Text("·").foregroundStyle(HelvetTheme.inkTertiary)
                            HStack(spacing: 4) {
                                MicroDot(HelvetTheme.warning, size: 5)
                                Text("Skipped")
                                    .foregroundStyle(HelvetTheme.warning)
                            }
                        }

                        if isQueued {
                            Text("·").foregroundStyle(HelvetTheme.inkTertiary)
                            HStack(spacing: 4) {
                                MicroDot(HelvetTheme.accent, size: 5)
                                Text("Queued")
                                    .foregroundStyle(HelvetTheme.accent)
                            }
                        }

                        if isDownloaded {
                            Text("·").foregroundStyle(HelvetTheme.inkTertiary)
                            HStack(spacing: 4) {
                                MicroDot(HelvetTheme.positive, size: 5)
                                Text("Offline")
                                    .foregroundStyle(HelvetTheme.positive)
                            }
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(HelvetTheme.inkSecondary)
                    .lineLimit(1)

                    if hasResumeProgress {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                MicroDot(HelvetTheme.accent, size: 5)
                                Text("Resume at \(formatTime(seconds: Int(savedProgress)))")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(HelvetTheme.accent)

                            if let totalDur = durationSecs, totalDur > 0 {
                                let pct = min(1.0, max(0.0, savedProgress / Double(totalDur)))
                                Capsule()
                                    .fill(HelvetTheme.surface)
                                    .frame(height: 3)
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(HelvetTheme.accent)
                                            .scaleEffect(x: CGFloat(pct), y: 1, anchor: .leading)
                                    }
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    EpisodeDownloadButton(
                        guid: guid,
                        isDownloaded: isDownloaded,
                        onTap: onDownloadTap
                    )

                    Button(action: onPlayTap) {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(isCurrent ? HelvetTheme.accentOnFill : HelvetTheme.inkPrimary)
                            .offset(x: isPlaying ? 0 : 1)
                            .frame(width: 38, height: 38)
                            .background(isCurrent ? HelvetTheme.accentFill : HelvetTheme.surface, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            if showSeparator {
                Rectangle()
                    .fill(HelvetTheme.hairline)
                    .frame(height: HelvetTheme.hairlineWidth)
                    .padding(.horizontal, 20)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Isolates `DownloadManager.downloadStates` observation to a single episode row so 5Hz download
/// progress updates never re-render the parent `PodcastDetailView` or sibling episode rows.
private struct EpisodeDownloadButton: View {
    let guid: String
    let isDownloaded: Bool
    let onTap: () -> Void

    @Bindable var downloadManager = DownloadManager.shared

    var body: some View {
        let downloadState = downloadManager.downloadStates[guid]

        Button(action: onTap) {
            if let state = downloadState, case .downloading(let pct) = state {
                ZStack {
                    ProgressView()
                        .tint(HelvetTheme.inkPrimary)
                        .scaleEffect(0.6)
                    Text("\(Int(pct * 100))%")
                        .font(.system(size: 8, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(HelvetTheme.inkSecondary)
                        .offset(y: 14)
                }
                .frame(width: 34, height: 34)
            } else if isDownloaded {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(HelvetTheme.positive)
                    .frame(width: 34, height: 34)
            } else {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(HelvetTheme.inkTertiary)
                    .frame(width: 34, height: 34)
            }
        }
        .buttonStyle(.plain)
    }
}
