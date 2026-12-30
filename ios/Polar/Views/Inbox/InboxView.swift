import SwiftUI
import SwiftData

struct InboxDetailTarget: Identifiable {
    var id: String { episode.guid }
    let podcastTarget: PodcastTarget
    let episode: APIEpisode
}

struct MyFlowItem: Identifiable {
    var id: String { "\(podcast.id)_\(episode.guid)" }
    let podcast: PodcastItem
    let episode: APIEpisode
    let isResuming: Bool
    let progressSecs: Double
    let lastPlayedAt: Date
}

struct InboxUndoAction: Identifiable, Equatable {
    enum Kind: Equatable {
        case queued(playNext: Bool)
        case skipped
    }

    let id = UUID()
    let episodeId: Int?
    let podcastId: Int
    let episodeGuid: String
    let episodeTitle: String
    let kind: Kind

    var label: String {
        switch kind {
        case .queued(let playNext):
            return playNext ? "Added to Play Next" : "Added to Queue"
        case .skipped:
            return "Skipped"
        }
    }

    var iconName: String {
        switch kind {
        case .queued:
            return "text.badge.checkmark"
        case .skipped:
            return "slash.circle.fill"
        }
    }
}

public struct InboxView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<NewEpisodeItem> { !$0.isDismissed }, sort: \.pubDate, order: .reverse)
    private var episodes: [NewEpisodeItem]
    @Query private var allPodcasts: [PodcastItem]
    @Query private var journalEntries: [JournalEntryItem]
    @Query(sort: \QueueEpisodeItem.position) private var queueItems: [QueueEpisodeItem]

    @Bindable var audioManager = AudioManager.shared
    @Bindable var syncManager = SyncManager.shared
    @State private var isRefreshing: Bool = false
    @State private var showSettings: Bool = false
    @State private var detailTarget: InboxDetailTarget?
    @State private var selectedPodcastTarget: PodcastTarget? = nil
    @State private var pendingPodcastTarget: PodcastTarget? = nil
    @State private var selectedEpisodeForPlaylist: NewEpisodeItem? = nil
    @State private var shareTarget: ShareTarget? = nil
    @State private var cacheReloadTrigger: Int = 0
    @State private var undoAction: InboxUndoAction? = nil
    @State private var undoDismissTask: Task<Void, Never>? = nil

    public let onOpenQueue: (() -> Void)?

    public init(onOpenQueue: (() -> Void)? = nil) {
        self.onOpenQueue = onOpenQueue
    }

    private var queuedGuids: Set<String> {
        Set(queueItems.map(\.episodeGuid))
    }

    private var flowItems: [MyFlowItem] {
        _ = cacheReloadTrigger
        var items: [MyFlowItem] = []
        let subscribed = allPodcasts.filter { $0.isSubscribed }
        let finishedGuids = Set(
            journalEntries
                .filter { $0.completionType == "finished" || $0.isSkipped || $0.completionType == "skipped" }
                .map(\.episodeGuid)
        )

        for pod in subscribed {
            var sourceEpisodes: [APIEpisode]
            if let cached = EpisodeCacheManager.shared.getCachedEpisodes(for: pod.id, allowDiskRead: false), !cached.isEmpty {
                sourceEpisodes = cached
            } else {
                let podInbox = episodes.filter { $0.podcastId == pod.id }
                sourceEpisodes = podInbox.map { chosen in
                    APIEpisode(
                        guid: chosen.episodeGuid,
                        title: chosen.title,
                        description: chosen.episodeDescription,
                        pub_date: chosen.pubDate != nil ? SyncManager.formatISO8601(chosen.pubDate!) : nil,
                        link: nil,
                        enclosure_url: chosen.enclosureUrl,
                        duration_secs: chosen.durationSecs,
                        played: false,
                        skipped: false,
                        completion_type: nil,
                        played_at: nil,
                        rating: nil,
                        is_queued: chosen.isQueued
                    )
                }
            }

            if let current = audioManager.currentEpisode,
               current.podcastId == pod.id,
               !sourceEpisodes.contains(where: { $0.guid == current.episodeGuid }) {
                let activeEp = APIEpisode(
                    guid: current.episodeGuid,
                    title: current.episodeTitle,
                    description: nil,
                    pub_date: nil,
                    link: current.episodeLink,
                    enclosure_url: current.enclosureUrl,
                    duration_secs: current.durationSecs,
                    played: false,
                    skipped: false,
                    completion_type: nil,
                    played_at: nil,
                    rating: nil,
                    is_queued: queuedGuids.contains(current.episodeGuid)
                )
                sourceEpisodes.insert(activeEp, at: 0)
            }

            guard !sourceEpisodes.isEmpty else { continue }

            let flow = FlowHelper.computeFlow(
                episodes: sourceEpisodes,
                syncOrder: pod.syncOrder,
                finishedGuids: finishedGuids,
                progressMap: audioManager.episodeProgressMap,
                currentEpisodeGuid: audioManager.currentEpisode?.episodeGuid,
                currentEpisodeTime: 0
            )

            if let resumingEp = flow.continueListening.first {
                let prog = audioManager.getSavedProgress(for: resumingEp.guid) ?? Double(resumingEp.progressSecs)
                let lastDate = (audioManager.currentEpisode?.episodeGuid == resumingEp.guid)
                    ? Date.distantFuture
                    : (audioManager.getSavedProgressEntry(for: resumingEp.guid)?.updatedAt ?? Date.distantPast)
                items.append(
                    MyFlowItem(
                        podcast: pod,
                        episode: resumingEp,
                        isResuming: true,
                        progressSecs: prog,
                        lastPlayedAt: lastDate
                    )
                )
            } else if let nextEp = flow.upNext.first {
                items.append(
                    MyFlowItem(
                        podcast: pod,
                        episode: nextEp,
                        isResuming: false,
                        progressSecs: 0,
                        lastPlayedAt: Date.distantPast
                    )
                )
            }
        }

        return items.sorted { lhs, rhs in
            if lhs.isResuming != rhs.isResuming {
                return lhs.isResuming
            }
            if lhs.isResuming && rhs.isResuming {
                return lhs.lastPlayedAt > rhs.lastPlayedAt
            }
            return lhs.podcast.title.localizedCaseInsensitiveCompare(rhs.podcast.title) == .orderedAscending
        }
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                HelvetTheme.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    HelvetRootHeader("What's New") {
                        #if !targetEnvironment(macCatalyst)
                        if let onOpenQueue, !queueItems.isEmpty {
                            Button {
                                onOpenQueue()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "list.bullet")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(HelvetTheme.accent)
                                    Text("\(queueItems.count)")
                                        .font(.system(.caption, design: .rounded, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundStyle(HelvetTheme.inkPrimary)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 40)
                                .background(HelvetTheme.surface, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open Queue, \(queueItems.count) episodes")
                            .accessibilityIdentifier("helvet.inbox.queueShortcut")
                        }
                        #endif

                        Button {
                            Task { await refreshInbox() }
                        } label: {
                            if syncManager.isSyncing || isRefreshing {
                                ProgressView()
                                    .tint(HelvetTheme.inkPrimary)
                                    .scaleEffect(0.8)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.callout.weight(.semibold))
                            }
                        }
                        .buttonStyle(.polarIcon)
                        .accessibilityLabel("Refresh episodes")
                        .accessibilityIdentifier("helvet.inbox.refresh")

                        #if !targetEnvironment(macCatalyst)
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape.fill")
                                .font(.callout.weight(.semibold))
                        }
                        .buttonStyle(.polarIcon)
                        .accessibilityLabel("Settings")
                        .accessibilityIdentifier("helvet.inbox.settings")
                        #endif
                    }

                    if episodes.isEmpty && flowItems.isEmpty {
                        emptyInboxView
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 24) {
                                if !flowItems.isEmpty {
                                    myFlowSection
                                }

                                if !episodes.isEmpty {
                                    VStack(alignment: .leading, spacing: 12) {
                                        HStack(alignment: .firstTextBaseline) {
                                            Text("New Releases")
                                                .font(.system(.title3, design: .rounded, weight: .bold))
                                                .foregroundStyle(HelvetTheme.inkPrimary)

                                            Spacer()

                                            Text("\(episodes.count)")
                                                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(HelvetTheme.inkTertiary)
                                        }
                                        .padding(.horizontal, 20)

                                        LazyVStack(spacing: 0) {
                                            ForEach(Array(episodes.enumerated()), id: \.element.id) { index, ep in
                                                inboxRow(for: ep, index: index)
                                                    .transition(
                                                        .asymmetric(
                                                            insertion: .opacity,
                                                            removal: .opacity.combined(with: .scale(scale: 0.97))
                                                        )
                                                    )

                                                if index < episodes.count - 1 {
                                                    Rectangle()
                                                        .fill(HelvetTheme.hairline)
                                                        .frame(height: HelvetTheme.hairlineWidth)
                                                        .padding(.leading, 78)
                                                        .padding(.trailing, 20)
                                                }
                                            }
                                        }
                                    }
                                } else {
                                    VStack(spacing: 10) {
                                        Image(systemName: "checkmark.seal.fill")
                                            .font(.system(size: 30))
                                            .foregroundStyle(HelvetTheme.positive)
                                        Text("Caught up on new releases")
                                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                            .foregroundStyle(HelvetTheme.inkSecondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 36)
                                }
                            }
                            .padding(.top, 8)
                            .padding(.bottom, 108)
                        }
                        .refreshable {
                            await refreshInbox()
                        }
                    }
                }

                if let activeUndo = undoAction {
                    VStack {
                        Spacer()
                        undoToastView(for: activeUndo)
                            .padding(.horizontal, 18)
                            .padding(.bottom, audioManager.currentEpisode != nil ? 82 : 18)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(10)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .sheet(item: $detailTarget, onDismiss: {
                if let pending = pendingPodcastTarget {
                    pendingPodcastTarget = nil
                    selectedPodcastTarget = pending
                }
            }) { target in
                EpisodeDetailSheet(
                    target: target.podcastTarget,
                    episode: target.episode,
                    onOpenPodcast: { podTarget in
                        pendingPodcastTarget = podTarget
                    }
                )
            }
            .navigationDestination(item: $selectedPodcastTarget) { target in
                PodcastDetailView(target: target)
            }
            .sheet(item: $selectedEpisodeForPlaylist) { ep in
                AddToPlaylistSheet(
                    episodeGuid: ep.episodeGuid,
                    episodeTitle: ep.title,
                    podcastId: ep.podcastId,
                    podcastTitle: ep.podcastTitle,
                    podcastArtworkUrl: ep.podcastArtworkUrl,
                    enclosureUrl: ep.enclosureUrl,
                    durationSecs: ep.durationSecs
                )
            }
            .sheet(item: $shareTarget) { target in
                ShareLinksSheet(target: target)
            }
            .task {
                await ensurePodcastCaches()
            }
        }
    }

    // MARK: - Airy Borderless New Releases Row

    private func inboxRow(for ep: NewEpisodeItem, index: Int) -> some View {
        let matchingPod = allPodcasts.first(where: { $0.id == ep.podcastId })
        let podTarget = matchingPod.map(PodcastTarget.init(podcast:)) ?? PodcastTarget(
            podcastId: ep.podcastId,
            title: ep.podcastTitle,
            artworkUrl: ep.podcastArtworkUrl
        )
        let isQueued = queuedGuids.contains(ep.episodeGuid)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Button {
                    selectedPodcastTarget = podTarget
                } label: {
                    AsyncArtworkView(urlString: ep.podcastArtworkUrl, size: 48, cornerRadius: 12)
                }
                .buttonStyle(.plain)

                Button {
                    let apiEp = APIEpisode(
                        guid: ep.episodeGuid,
                        title: ep.title,
                        description: ep.episodeDescription,
                        pub_date: ep.pubDate != nil ? SyncManager.formatISO8601(ep.pubDate!) : nil,
                        link: nil,
                        enclosure_url: ep.enclosureUrl,
                        duration_secs: ep.durationSecs,
                        played: false,
                        skipped: false,
                        completion_type: nil,
                        played_at: nil,
                        rating: nil,
                        is_queued: isQueued
                    )
                    detailTarget = InboxDetailTarget(podcastTarget: podTarget, episode: apiEp)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(ep.podcastTitle)
                                .font(.system(.caption, design: .rounded, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkSecondary)
                                .lineLimit(1)

                            if let pub = ep.pubDate {
                                Text("·")
                                    .font(.caption.bold())
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                                Text(relativeDateString(for: pub))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                                    .lineLimit(1)
                            }

                            if let dur = ep.durationSecs {
                                Text("·")
                                    .font(.caption.bold())
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                                Text(formatTime(seconds: dur))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                                    .lineLimit(1)
                            }
                        }

                        Text(ep.title)
                            .font(.system(.body, design: .rounded, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)

                        if let desc = ep.episodeDescription, !desc.isEmpty {
                            Text(cleanHTML(desc))
                                .font(.subheadline)
                                .foregroundStyle(HelvetTheme.inkSecondary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("helvet.inbox.release.open.\(index)")

                Menu {
                    Button {
                        selectedPodcastTarget = podTarget
                    } label: {
                        Label("View Podcast", systemImage: "radio.fill")
                    }

                    Button {
                        queueAndDismissEpisode(ep, playNext: true)
                    } label: {
                        Label("Play Next", systemImage: "text.insert")
                    }

                    Button {
                        selectedEpisodeForPlaylist = ep
                    } label: {
                        Label("Add to Playlist", systemImage: "music.note.list")
                    }

                    Button {
                        shareTarget = ShareTarget(
                            podcastId: ep.podcastId,
                            feedUrl: matchingPod?.feedUrl,
                            podcastTitle: ep.podcastTitle,
                            artworkUrl: ep.podcastArtworkUrl,
                            episodeGuid: ep.episodeGuid,
                            episodeTitle: ep.title
                        )
                    } label: {
                        Label("Share Episode", systemImage: "square.and.arrow.up")
                    }

                    Divider()

                    Button {
                        dismissEpisodeOnly(ep)
                    } label: {
                        Label("Dismiss Only (Keep Unplayed)", systemImage: "eye.slash.fill")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HelvetTheme.inkTertiary)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More actions")
            }

            // Borderless Warm-Stone Capsule Action Strip
            HStack(spacing: 8) {
                Button {
                    playEpisode(ep)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HelvetTheme.accent)
                        Text("Play")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(HelvetTheme.surface, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    queueAndDismissEpisode(ep, playNext: false)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "text.badge.plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                        Text("Queue")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(HelvetTheme.surface, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    skipEpisode(ep)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slash.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(HelvetTheme.inkSecondary)
                        Text("Skip")
                            .font(.system(.subheadline, design: .rounded, weight: .medium))
                            .foregroundStyle(HelvetTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(HelvetTheme.surface, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("helvet.inbox.skip.\(index)")
            }
            #if targetEnvironment(macCatalyst)
            .frame(maxWidth: 420)
            #endif
            .padding(.leading, 60)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("helvet.inbox.release.\(index)")
        .contextMenu {
            Button {
                selectedPodcastTarget = podTarget
            } label: {
                Label("View Podcast (\(ep.podcastTitle))", systemImage: "radio.fill")
            }

            Button {
                playEpisode(ep)
            } label: {
                Label("Play Now", systemImage: "play.fill")
            }

            Button {
                queueAndDismissEpisode(ep, playNext: true)
            } label: {
                Label("Play Next", systemImage: "text.insert")
            }

            Button {
                queueAndDismissEpisode(ep, playNext: false)
            } label: {
                Label("Add to Queue", systemImage: "text.badge.plus")
            }

            Button {
                selectedEpisodeForPlaylist = ep
            } label: {
                Label("Add to Playlist", systemImage: "music.note.list")
            }

            Button {
                shareTarget = ShareTarget(
                    podcastId: ep.podcastId,
                    feedUrl: matchingPod?.feedUrl,
                    podcastTitle: ep.podcastTitle,
                    artworkUrl: ep.podcastArtworkUrl,
                    episodeGuid: ep.episodeGuid,
                    episodeTitle: ep.title
                )
            } label: {
                Label("Share Episode", systemImage: "square.and.arrow.up")
            }

            Divider()

            Button(role: .destructive) {
                skipEpisode(ep)
            } label: {
                Label("Skip Episode", systemImage: "slash.circle.fill")
            }
        }
    }

    private func undoToastView(for action: InboxUndoAction) -> some View {
        HStack(spacing: 10) {
            MicroDot(action.kind == .skipped ? HelvetTheme.warning : HelvetTheme.accent, size: 7)

            VStack(alignment: .leading, spacing: 1) {
                Text(action.label)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkPrimary)

                Text(action.episodeTitle)
                    .font(.caption)
                    .foregroundStyle(HelvetTheme.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                performUndo(action)
            } label: {
                Text("Undo")
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(HelvetTheme.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(HelvetTheme.canvas, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("helvet.inbox.undo")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(HelvetTheme.surface, in: RoundedRectangle(cornerRadius: HelvetTheme.radiusCard, style: .continuous))
        .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 4)
    }

    private var emptyInboxView: some View {
        VStack(spacing: 16) {
            Spacer()

            ZStack {
                Circle()
                    .fill(HelvetTheme.surface)
                    .frame(width: 76, height: 76)
                Image(systemName: "tray.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkTertiary)
            }

            Text("All Caught Up")
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(HelvetTheme.inkPrimary)

            Text("New episodes from your subscribed podcasts will automatically appear here as they are released.")
                .font(.subheadline)
                .foregroundStyle(HelvetTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            Button {
                Task { await refreshInbox() }
            } label: {
                Text("Check for New Episodes")
            }
            .buttonStyle(.polarPrimary)
            .padding(.top, 4)

            Spacer()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("helvet.inbox.emptyState")
    }

    // MARK: - Actions

    private func makePlayable(from ep: NewEpisodeItem) -> PlayableEpisode? {
        guard let enc = ep.enclosureUrl, !enc.isEmpty else { return nil }
        let matchingPod = allPodcasts.first(where: { $0.id == ep.podcastId })
        return PlayableEpisode(
            podcastId: ep.podcastId,
            podcastTitle: ep.podcastTitle,
            podcastArtworkUrl: ep.podcastArtworkUrl,
            episodeGuid: ep.episodeGuid,
            episodeTitle: ep.title,
            enclosureUrl: enc,
            durationSecs: ep.durationSecs,
            feedUrl: matchingPod?.feedUrl
        )
    }

    private func playEpisode(_ ep: NewEpisodeItem) {
        guard let playable = makePlayable(from: ep) else { return }
        audioManager.play(episode: playable, startAt: -1, source: .standalone)

        let epId = ep.id
        withAnimation(.snappy(duration: 0.26)) {
            ep.isDismissed = true
        }
        try? modelContext.save()

        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()

        SyncManager.shared.dismissInboxEpisode(id: epId, modelContext: modelContext)
    }

    private func queueAndDismissEpisode(_ ep: NewEpisodeItem, playNext: Bool) {
        guard let playable = makePlayable(from: ep) else { return }
        let epId = ep.id
        let podId = ep.podcastId
        let epGuid = ep.episodeGuid
        let epTitle = ep.title

        QueueManager.shared.addToQueue(episode: playable, playNext: playNext, modelContext: modelContext)
        withAnimation(.snappy(duration: 0.26)) {
            ep.isQueued = true
            ep.isDismissed = true
        }
        try? modelContext.save()

        showUndoToast(InboxUndoAction(
            episodeId: epId,
            podcastId: podId,
            episodeGuid: epGuid,
            episodeTitle: epTitle,
            kind: .queued(playNext: playNext)
        ))

        SyncManager.shared.dismissInboxEpisode(id: epId, modelContext: modelContext)
    }

    private func skipEpisode(_ ep: NewEpisodeItem) {
        let epId = ep.id
        let epGuid = ep.episodeGuid
        let epTitle = ep.title
        let podId = ep.podcastId
        let matchingPod = allPodcasts.first(where: { $0.id == podId })

        let playable = PlayableEpisode(
            podcastId: podId,
            podcastTitle: ep.podcastTitle,
            podcastArtworkUrl: ep.podcastArtworkUrl,
            episodeGuid: epGuid,
            episodeTitle: epTitle,
            enclosureUrl: ep.enclosureUrl ?? "",
            durationSecs: ep.durationSecs,
            feedUrl: matchingPod?.feedUrl
        )

        withAnimation(.snappy(duration: 0.26)) {
            SyncManager.shared.skipEpisode(
                episode: playable,
                inboxItemId: epId,
                modelContext: modelContext
            )
            cacheReloadTrigger += 1
        }

        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()

        showUndoToast(InboxUndoAction(
            episodeId: epId,
            podcastId: podId,
            episodeGuid: epGuid,
            episodeTitle: epTitle,
            kind: .skipped
        ))
    }

    private func skipFlowEpisode(_ item: MyFlowItem) {
        let epGuid = item.episode.guid
        let matchingInboxId = episodes.first(where: { $0.episodeGuid == epGuid })?.id

        let playable = PlayableEpisode(
            podcastId: item.podcast.id,
            podcastTitle: item.podcast.title,
            podcastArtworkUrl: item.podcast.artworkUrl,
            episodeGuid: epGuid,
            episodeTitle: item.episode.title,
            enclosureUrl: item.episode.enclosure_url ?? "",
            durationSecs: item.episode.duration_secs,
            feedUrl: item.podcast.feedUrl,
            episodeLink: item.episode.link
        )

        withAnimation(.snappy(duration: 0.26)) {
            SyncManager.shared.skipEpisode(
                episode: playable,
                inboxItemId: matchingInboxId,
                modelContext: modelContext
            )
            cacheReloadTrigger += 1
        }

        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()

        showUndoToast(InboxUndoAction(
            episodeId: matchingInboxId,
            podcastId: item.podcast.id,
            episodeGuid: epGuid,
            episodeTitle: item.episode.title,
            kind: .skipped
        ))
    }

    private func dismissEpisodeOnly(_ ep: NewEpisodeItem) {
        let epId = ep.id
        withAnimation(.snappy(duration: 0.26)) {
            ep.isDismissed = true
        }
        try? modelContext.save()

        SyncManager.shared.dismissInboxEpisode(id: epId, modelContext: modelContext)
    }

    private func showUndoToast(_ action: InboxUndoAction) {
        undoDismissTask?.cancel()
        withAnimation(.snappy(duration: 0.24)) {
            undoAction = action
        }
        undoDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.24)) {
                if undoAction?.id == action.id {
                    undoAction = nil
                }
            }
        }
    }

    private func performUndo(_ action: InboxUndoAction) {
        undoDismissTask?.cancel()
        withAnimation(.snappy(duration: 0.24)) {
            undoAction = nil
        }

        let targetId = action.episodeId
        let targetGuid = action.episodeGuid

        switch action.kind {
        case .queued:
            QueueManager.shared.remove(episodeGuid: targetGuid, modelContext: modelContext)
            if let inboxId = targetId {
                let desc = FetchDescriptor<NewEpisodeItem>(predicate: #Predicate { $0.id == inboxId })
                if let item = try? modelContext.fetch(desc).first {
                    withAnimation(.snappy(duration: 0.26)) {
                        item.isDismissed = false
                        item.isQueued = false
                    }
                    try? modelContext.save()
                }
                SyncManager.shared.undismissInboxEpisode(id: inboxId, modelContext: modelContext)
            }

        case .skipped:
            withAnimation(.snappy(duration: 0.26)) {
                SyncManager.shared.unskipEpisode(
                    podcastId: action.podcastId,
                    episodeGuid: targetGuid,
                    inboxItemId: targetId,
                    modelContext: modelContext
                )
                cacheReloadTrigger += 1
            }
        }
    }

    private func refreshInbox() async {
        isRefreshing = true
        defer { isRefreshing = false }
        await syncManager.sync(modelContext: modelContext, force: true)
    }

    private func relativeDateString(for date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: - My Flow Section (Warm Stone Borderless 20pt Tiles)

    private var myFlowSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("My Flow")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(HelvetTheme.inkPrimary)

                Text("Resume & next up")
                    .font(.caption)
                    .foregroundStyle(HelvetTheme.inkTertiary)
                    .lineLimit(1)

                Spacer()
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(flowItems.enumerated()), id: \.element.id) { index, item in
                        myFlowCard(item, index: index)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func myFlowCard(_ item: MyFlowItem, index: Int) -> some View {
        let isCurrent = audioManager.currentEpisode?.episodeGuid == item.episode.guid
        let isPlaying = isCurrent && audioManager.isPlaying
        let isQueued = queuedGuids.contains(item.episode.guid)
        let cardHeight: CGFloat = 112

        return Button {
            detailTarget = InboxDetailTarget(
                podcastTarget: PodcastTarget(podcast: item.podcast),
                episode: item.episode
            )
        } label: {
            HStack(spacing: 0) {
                // Full-height, flush-left square artwork (inherits 20pt left corners, straight vertical right edge)
                ZStack {
                    AsyncArtworkView(urlString: item.podcast.artworkUrl, size: cardHeight, cornerRadius: 0)

                    Button {
                        togglePlayFlow(item)
                    } label: {
                        Circle()
                            .fill(isPlaying ? HelvetTheme.accentFill : Color.black.opacity(0.62))
                            .frame(width: 34, height: 34)
                            .overlay(
                                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(isPlaying ? HelvetTheme.accentOnFill : Color.white)
                                    .offset(x: isPlaying ? 0 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
                .frame(width: cardHeight, height: cardHeight)

                // Right panel: episode metadata + flush bottom progress hairline
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.podcast.title)
                            .font(.system(.caption, design: .rounded, weight: .semibold))
                            .foregroundStyle(isCurrent || item.isResuming ? HelvetTheme.accent : HelvetTheme.inkSecondary)
                            .lineLimit(1)

                        Text(item.episode.title)
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        HStack(spacing: 6) {
                            if isCurrent && item.progressSecs < 1 {
                                MicroDotPill(HelvetTheme.accent, label: isPlaying ? "Playing" : "Paused", onSurfaceBackground: true)
                            } else if item.isResuming {
                                Text("Resume \(formatTime(seconds: Int(item.progressSecs)))")
                                    .font(.system(.caption2, design: .rounded, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.accent)
                            } else if let dur = item.episode.duration_secs {
                                Text(formatDuration(seconds: dur))
                                    .font(.caption2.weight(.medium))
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                            }

                            if item.podcast.syncOrder == "oldest_first" {
                                Text("· Oldest")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                            }
                        }
                        .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    if item.isResuming, let dur = item.episode.duration_secs, dur > 0 {
                        let ratio = min(1.0, max(0.0, item.progressSecs / Double(dur)))
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(HelvetTheme.surfaceSubtle)
                                Rectangle().fill(HelvetTheme.accent).frame(width: geo.size.width * CGFloat(ratio))
                            }
                        }
                        .frame(height: 3)
                    } else {
                        Color.clear.frame(height: 3)
                    }
                }
                .frame(width: 184, height: cardHeight)
            }
            .frame(height: cardHeight)
            .background(HelvetTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: HelvetTheme.radiusCard, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("helvet.inbox.flow.\(index)")
        .contextMenu {
            Button {
                selectedPodcastTarget = PodcastTarget(podcast: item.podcast)
            } label: {
                Label("View Podcast (\(item.podcast.title))", systemImage: "radio.fill")
            }

            Button {
                togglePlayFlow(item)
            } label: {
                Label(isPlaying ? "Pause" : (item.isResuming ? "Resume Now" : "Play Now"), systemImage: isPlaying ? "pause.fill" : "play.fill")
            }

            Button {
                enqueueFlowEpisode(item, playNext: true)
            } label: {
                Label("Play Next", systemImage: "text.insert")
            }

            Button {
                if isQueued {
                    QueueManager.shared.remove(episodeGuid: item.episode.guid, modelContext: modelContext)
                } else {
                    enqueueFlowEpisode(item, playNext: false)
                }
            } label: {
                Label(isQueued ? "Remove from Queue" : "Add to Queue", systemImage: isQueued ? "minus.circle.fill" : "plus.circle.fill")
            }

            Button {
                shareTarget = ShareTarget(
                    podcastId: item.podcast.id,
                    feedUrl: item.podcast.feedUrl,
                    podcastTitle: item.podcast.title,
                    artworkUrl: item.podcast.artworkUrl,
                    episodeGuid: item.episode.guid,
                    episodeTitle: item.episode.title,
                    episodeLink: item.episode.link
                )
            } label: {
                Label("Share Episode", systemImage: "square.and.arrow.up")
            }

            Divider()

            Button(role: .destructive) {
                skipFlowEpisode(item)
            } label: {
                Label("Skip Episode", systemImage: "slash.circle.fill")
            }
        }
    }

    private func togglePlayFlow(_ item: MyFlowItem) {
        if audioManager.currentEpisode?.episodeGuid == item.episode.guid {
            audioManager.togglePlayPause()
        } else {
            guard let enc = item.episode.enclosure_url, !enc.isEmpty else { return }
            let playable = PlayableEpisode(
                podcastId: item.podcast.id,
                podcastTitle: item.podcast.title,
                podcastArtworkUrl: item.podcast.artworkUrl,
                episodeGuid: item.episode.guid,
                episodeTitle: item.episode.title,
                enclosureUrl: enc,
                durationSecs: item.episode.duration_secs,
                feedUrl: item.podcast.feedUrl,
                episodeLink: item.episode.link
            )
            audioManager.play(episode: playable, startAt: -1, source: .podcastFlow(podcastId: item.podcast.id))
        }
    }

    private func enqueueFlowEpisode(_ item: MyFlowItem, playNext: Bool) {
        guard let enc = item.episode.enclosure_url, !enc.isEmpty else { return }
        let playable = PlayableEpisode(
            podcastId: item.podcast.id,
            podcastTitle: item.podcast.title,
            podcastArtworkUrl: item.podcast.artworkUrl,
            episodeGuid: item.episode.guid,
            episodeTitle: item.episode.title,
            enclosureUrl: enc,
            durationSecs: item.episode.duration_secs,
            feedUrl: item.podcast.feedUrl,
            episodeLink: item.episode.link
        )
        QueueManager.shared.addToQueue(episode: playable, playNext: playNext, modelContext: modelContext)
    }

    private func ensurePodcastCaches() async {
        let subscribedIds = allPodcasts.filter { $0.isSubscribed }.map(\.id)
        guard !subscribedIds.isEmpty else { return }

        let loadedFromDisk = await EpisodeCacheManager.shared.preloadFromDisk(for: subscribedIds)
        if loadedFromDisk {
            await MainActor.run {
                cacheReloadTrigger += 1
            }
        }

        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return
        }
        #endif

        var fetchedAny = false
        let subPods = allPodcasts.filter { $0.isSubscribed && !$0.feedUrl.isEmpty }
        for pod in subPods {
            if Task.isCancelled { break }
            if EpisodeCacheManager.shared.getCachedEpisodes(for: pod.id, allowDiskRead: false) == nil {
                if let res = try? await RSSFeedService.shared.fetchFeed(urlString: pod.feedUrl),
                   case .updated(let parsed) = res {
                    EpisodeCacheManager.shared.saveEpisodes(parsed.episodes, for: pod.id)
                    fetchedAny = true
                }
                await Task.yield()
            }
        }
        if fetchedAny {
            await MainActor.run {
                cacheReloadTrigger += 1
            }
        }
    }

    private func formatDuration(seconds: Int) -> String {
        let hrs = seconds / 3600
        let mins = (seconds % 3600) / 60
        if hrs > 0 {
            return "\(hrs)h \(mins)m"
        }
        return "\(mins)m"
    }
}
