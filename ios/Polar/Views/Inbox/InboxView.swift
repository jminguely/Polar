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
            return "slash.circle"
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

            // Ensure a currently playing episode from this podcast immediately surfaces in My Flow
            // even if it was just dismissed from New Releases and isn't in the podcast cache yet.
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

            // Intentionally avoid reading audioManager.currentTime here so InboxView never re-renders at 2Hz during playback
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

        // Surface in-progress/resumable shows first (most recently played first), then remaining shows alphabetically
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
                BrandTheme.bgPrimary.ignoresSafeArea()

                if episodes.isEmpty && flowItems.isEmpty {
                    emptyInboxView
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            if !flowItems.isEmpty {
                                myFlowSection
                            }

                            if !episodes.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text("NEW RELEASES")
                                            .font(.system(size: 12, weight: .heavy))
                                            .tracking(1.2)
                                            .foregroundStyle(BrandTheme.textPrimary)

                                        Spacer()

                                        Text("\(episodes.count) \(episodes.count == 1 ? "episode" : "episodes")")
                                            .font(.system(size: 12).monospacedDigit())
                                            .foregroundStyle(HelvetTheme.inkTertiary)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.top, flowItems.isEmpty ? 8 : 4)

                                    LazyVStack(spacing: 12) {
                                        ForEach(episodes) { ep in
                                            inboxCard(for: ep)
                                                .transition(
                                                    .asymmetric(
                                                        insertion: .opacity,
                                                        removal: .opacity.combined(with: .scale(scale: 0.96))
                                                    )
                                                )
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            } else {
                                VStack(spacing: 10) {
                                    Image(systemName: "checkmark.seal")
                                        .font(.system(size: 32))
                                        .foregroundStyle(BrandTheme.emerald)
                                    Text("Caught up on new releases")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(BrandTheme.textSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 30)
                            }
                        }
                        .padding(.bottom, 90)
                    }
                    .refreshable {
                        await refreshInbox()
                    }
                }

                if let activeUndo = undoAction {
                    VStack {
                        Spacer()
                        undoToastView(for: activeUndo)
                            .padding(.horizontal, 16)
                            .padding(.bottom, audioManager.currentEpisode != nil ? 76 : 16)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(10)
                }
            }
            .navigationTitle("What's New")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(BrandTheme.textSecondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await refreshInbox() }
                    } label: {
                        if syncManager.isSyncing || isRefreshing {
                            ProgressView()
                                .tint(BrandTheme.cyan)
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(BrandTheme.cyan)
                        }
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .sheet(item: $detailTarget) { target in
                EpisodeDetailSheet(target: target.podcastTarget, episode: target.episode)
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

    private func inboxCard(for ep: NewEpisodeItem) -> some View {
        let matchingPod = allPodcasts.first(where: { $0.id == ep.podcastId })
        let podTarget = matchingPod.map(PodcastTarget.init(podcast:)) ?? PodcastTarget(
            podcastId: ep.podcastId,
            title: ep.podcastTitle,
            artworkUrl: ep.podcastArtworkUrl
        )
        let isQueued = queuedGuids.contains(ep.episodeGuid)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                NavigationLink(destination: PodcastDetailView(target: podTarget)) {
                    inboxHeaderRow(for: ep, showChevron: true)
                }
                .buttonStyle(.plain)

                Menu {
                    NavigationLink(destination: PodcastDetailView(target: podTarget)) {
                        Label("View Podcast", systemImage: "radio")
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
                        Label("Dismiss Only (Keep Unplayed)", systemImage: "eye.slash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HelvetTheme.inkTertiary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More actions")
            }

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
                VStack(alignment: .leading, spacing: 6) {
                    Text(ep.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HelvetTheme.inkPrimary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)

                    if let desc = ep.episodeDescription, !desc.isEmpty {
                        Text(cleanHTML(desc))
                            .font(.system(size: 13))
                            .foregroundStyle(HelvetTheme.inkSecondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Rectangle()
                .fill(HelvetTheme.hairline)
                .frame(height: HelvetTheme.hairlineWidth)

            HStack(spacing: 8) {
                Button {
                    playEpisode(ep)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(HelvetTheme.accent)
                        Text("Play")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(HelvetTheme.surfaceSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous)
                            .stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    queueAndDismissEpisode(ep, playNext: false)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                        Text("Queue")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(HelvetTheme.surfaceSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous)
                            .stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    skipEpisode(ep)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slash.circle")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkSecondary)
                        Text("Skip")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(HelvetTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous)
                            .stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .polarCard(cornerRadius: 14)
        .contextMenu {
            NavigationLink(destination: PodcastDetailView(target: podTarget)) {
                Label("View Podcast (\(ep.podcastTitle))", systemImage: "radio")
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
                Label("Skip Episode", systemImage: "slash.circle")
            }
        }
    }

    private func undoToastView(for action: InboxUndoAction) -> some View {
        HStack(spacing: 10) {
            Image(systemName: action.iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(action.kind == .skipped ? HelvetTheme.warning : HelvetTheme.accent)

            VStack(alignment: .leading, spacing: 1) {
                Text(action.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkPrimary)

                Text(action.episodeTitle)
                    .font(.system(size: 11))
                    .foregroundStyle(HelvetTheme.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                performUndo(action)
            } label: {
                Text("Undo")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(HelvetTheme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(HelvetTheme.surfaceSubtle)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(HelvetTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 12, x: 0, y: 4)
    }

    private var emptyInboxView: some View {
        VStack(spacing: 16) {
            Image(systemName: "tray")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(BrandTheme.textMuted)

            Text("All Caught Up!")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(BrandTheme.textPrimary)

            Text("New episodes from your subscribed podcasts will automatically appear here as they are released.")
                .font(.system(size: 14))
                .foregroundStyle(BrandTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            HStack(spacing: 12) {
                Button {
                    Task { await refreshInbox() }
                } label: {
                    Text("Check for New Episodes")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(BrandTheme.cyan)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(BrandTheme.bgSecondary)
                        .clipShape(Capsule())
                }

                Button {
                    showSettings = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape.fill")
                        Text("Settings")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(BrandTheme.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(BrandTheme.bgCard)
                    .clipShape(Capsule())
                }
            }
            .padding(.top, 8)
        }
    }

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

        SyncManager.shared.dismissInboxEpisode(id: epId)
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

        SyncManager.shared.dismissInboxEpisode(id: epId)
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

        SyncManager.shared.dismissInboxEpisode(id: epId)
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
                SyncManager.shared.undismissInboxEpisode(id: inboxId)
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
        try? await APIClient.shared.refreshInbox()
        await syncManager.sync(modelContext: modelContext, force: true)
    }

    private func inboxHeaderRow(for ep: NewEpisodeItem, showChevron: Bool) -> some View {
        HStack(spacing: 10) {
            AsyncArtworkView(urlString: ep.podcastArtworkUrl, size: 40, cornerRadius: 8)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(ep.podcastTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HelvetTheme.inkPrimary)
                        .lineLimit(1)

                    if showChevron {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(HelvetTheme.inkTertiary)
                    }
                }

                HStack(spacing: 5) {
                    if let pub = ep.pubDate {
                        Text(relativeDateString(for: pub))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(HelvetTheme.inkTertiary)
                    }

                    if ep.pubDate != nil && ep.durationSecs != nil {
                        Text("·")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(HelvetTheme.inkTertiary)
                    }

                    if let dur = ep.durationSecs {
                        Text(formatTime(seconds: dur))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(HelvetTheme.inkSecondary)
                    }
                }
            }

            Spacer(minLength: 4)
        }
    }

    private func relativeDateString(for date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func cleanHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression, range: nil)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - My Flow Components
    private var myFlowSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(BrandTheme.cyan)

                Text("MY FLOW")
                    .font(.system(size: 12, weight: .heavy))
                    .tracking(1.2)
                    .foregroundStyle(BrandTheme.textPrimary)

                Text("• Resume & Next up")
                    .font(.system(size: 12))
                    .foregroundStyle(BrandTheme.textMuted)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if let onOpenQueue {
                    Button {
                        onOpenQueue()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(HelvetTheme.accent)

                            Text(queueItems.isEmpty ? "Queue" : "Queue · \(queueItems.count)")
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(HelvetTheme.inkPrimary)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(HelvetTheme.inkTertiary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(HelvetTheme.surfaceSubtle)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(queueItems.isEmpty ? "Open Queue" : "Open Queue, \(queueItems.count) episodes")
                }
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(flowItems) { item in
                        myFlowCard(item)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private func myFlowCard(_ item: MyFlowItem) -> some View {
        let isCurrent = audioManager.currentEpisode?.episodeGuid == item.episode.guid
        let isPlaying = isCurrent && audioManager.isPlaying
        let isQueued = queuedGuids.contains(item.episode.guid)

        return Button {
            detailTarget = InboxDetailTarget(
                podcastTarget: PodcastTarget(podcast: item.podcast),
                episode: item.episode
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    ZStack {
                        AsyncArtworkView(urlString: item.podcast.artworkUrl, size: 68, cornerRadius: 14)

                        Button {
                            togglePlayFlow(item)
                        } label: {
                            Circle()
                                .fill(Color.black.opacity(0.65))
                                .frame(width: 32, height: 32)
                                .overlay(
                                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(BrandTheme.cyan)
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.podcast.title)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(BrandTheme.cyan)
                            .lineLimit(1)

                        Text(item.episode.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BrandTheme.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 6) {
                            if isCurrent && item.progressSecs < 1 {
                                Text(isPlaying ? "Playing" : "Paused")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(BrandTheme.cyan)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(BrandTheme.cyan.opacity(0.16))
                                    .clipShape(Capsule())
                            } else if item.isResuming {
                                Text("Resume \(formatTime(seconds: Int(item.progressSecs)))")
                                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                                    .foregroundStyle(BrandTheme.cyan)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(BrandTheme.cyan.opacity(0.16))
                                    .clipShape(Capsule())
                            } else if let dur = item.episode.duration_secs {
                                Text(formatDuration(seconds: dur))
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(BrandTheme.textMuted)
                            }

                            if item.podcast.syncOrder == "oldest_first" {
                                Text("Oldest")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(BrandTheme.amber)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(BrandTheme.amber.opacity(0.15))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .frame(width: 175, alignment: .leading)
                }

                if item.isResuming, let dur = item.episode.duration_secs, dur > 0 {
                    let ratio = min(1.0, max(0.0, item.progressSecs / Double(dur)))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.12))
                            Capsule().fill(BrandTheme.cyan).frame(width: geo.size.width * CGFloat(ratio))
                        }
                    }
                    .frame(height: 3)
                }
            }
            .padding(10)
            .polarCard(cornerRadius: 16)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke((isCurrent || item.isResuming) ? BrandTheme.cyan.opacity(isCurrent ? 0.7 : 0.35) : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            NavigationLink(destination: PodcastDetailView(podcast: item.podcast)) {
                Label("View Podcast (\(item.podcast.title))", systemImage: "radio")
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
                Label(isQueued ? "Remove from Queue" : "Add to Queue", systemImage: isQueued ? "minus.circle" : "plus")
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
                Label("Skip Episode", systemImage: "slash.circle")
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

        // 1. Preload any existing disk caches into memory off the main thread
        let loadedFromDisk = await EpisodeCacheManager.shared.preloadFromDisk(for: subscribedIds)
        if loadedFromDisk {
            await MainActor.run {
                cacheReloadTrigger += 1
            }
        }

        // 2. Fetch missing podcast episode lists from backend in background (throttled, non-blocking)
        var fetchedAny = false
        for podId in subscribedIds {
            if Task.isCancelled { break }
            if EpisodeCacheManager.shared.getCachedEpisodes(for: podId, allowDiskRead: false) == nil {
                if let eps = try? await APIClient.shared.fetchPodcastEpisodes(podcastId: podId) {
                    EpisodeCacheManager.shared.saveEpisodes(eps, for: podId)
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
