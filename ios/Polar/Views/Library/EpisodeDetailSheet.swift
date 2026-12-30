import SwiftUI
import SwiftData

public struct EpisodeDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    public let target: PodcastTarget
    public let episode: APIEpisode
    public let onOpenPodcast: ((PodcastTarget) -> Void)?
    private let cleanedDescription: String

    @Query private var queueItems: [QueueEpisodeItem]
    @Query private var journalEntries: [JournalEntryItem]

    @Bindable var audioManager = AudioManager.shared
    @Bindable var downloadManager = DownloadManager.shared

    @State private var isSkipped: Bool
    @State private var isPlayed: Bool
    @State private var showAddToPlaylistSheet: Bool = false
    @State private var showShareSheet: Bool = false

    public init(
        podcast: PodcastItem,
        episode: APIEpisode,
        onOpenPodcast: ((PodcastTarget) -> Void)? = nil
    ) {
        self.init(target: PodcastTarget(podcast: podcast), episode: episode, onOpenPodcast: onOpenPodcast)
    }

    public init(
        target: PodcastTarget,
        episode: APIEpisode,
        onOpenPodcast: ((PodcastTarget) -> Void)? = nil
    ) {
        self.target = target
        self.episode = episode
        self.onOpenPodcast = onOpenPodcast
        self.cleanedDescription = Self.formatDescription(episode.description ?? "")
        let epGuid = episode.guid
        _queueItems = Query(filter: #Predicate<QueueEpisodeItem> { $0.episodeGuid == epGuid })
        _journalEntries = Query(filter: #Predicate<JournalEntryItem> { $0.episodeGuid == epGuid })
        self._isSkipped = State(initialValue: episode.skipped)
        self._isPlayed = State(initialValue: episode.played)
    }

    private static func formatDescription(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var text = raw
        // Convert HTML block/line tags into natural paragraph breaks before stripping tags
        text = text.replacingOccurrences(of: "(?i)</p\\s*>", with: "\n\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?i)</(div|li|h[1-6])\\s*>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?i)<li[^>]*>", with: "• ", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)

        let entities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&#39;", "'"),
            ("&#x27;", "'"),
            ("&apos;", "'"),
            ("&quot;", "\""),
            ("&mdash;", "—"),
            ("&ndash;", "–"),
            ("&rsquo;", "’"),
            ("&lsquo;", "‘"),
            ("&ldquo;", "“"),
            ("&rdquo;", "”"),
            ("&hellip;", "…"),
            ("&amp;", "&")
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }

        // Normalize lines and collapse excessive blank lines
        let normalizedLines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)

        return normalizedLines.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isQueued: Bool {
        queueItems.contains(where: { $0.episodeGuid == episode.guid })
    }

    private var isCurrentEpisode: Bool {
        audioManager.currentEpisode?.episodeGuid == episode.guid
    }

    private var isCurrentlyPlaying: Bool {
        isCurrentEpisode && audioManager.isPlaying
    }

    private var isDownloaded: Bool {
        downloadManager.isDownloaded(guid: episode.guid)
    }

    private var currentProgress: Double {
        if let local = audioManager.getSavedProgress(for: episode.guid), local > 0 {
            return local
        }
        return Double(episode.progressSecs)
    }

    private var isResumable: Bool {
        currentProgress > 10 && !(isPlayed || isSkipped)
    }

    private var remainingSecs: Int? {
        guard let dur = episode.durationSecs, dur > 0 else { return nil }
        return max(0, dur - Int(currentProgress))
    }

    private var progressFraction: Double? {
        guard let dur = episode.durationSecs, dur > 0 else { return nil }
        return min(1.0, max(0.0, currentProgress / Double(dur)))
    }

    private var shareTarget: ShareTarget {
        ShareTarget(
            podcastId: target.podcastId,
            feedUrl: target.feedUrl,
            podcastTitle: target.title,
            artworkUrl: target.artworkUrl,
            episodeGuid: episode.guid,
            episodeTitle: episode.title,
            episodeLink: episode.link
        )
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                HelvetTheme.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        headerSection
                        playbackSection
                        quickActionsBar

                        Rectangle()
                            .fill(HelvetTheme.hairline)
                            .frame(height: HelvetTheme.hairlineWidth)

                        notesSection
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.system(.body, design: .rounded, weight: .medium))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                    .accessibilityIdentifier("helvet.episodeDetail.done")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 10) {
                        Button {
                            showShareSheet = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                        }
                        .accessibilityLabel("Share Episode")
                        .accessibilityIdentifier("helvet.episodeDetail.share")

                        Menu {
                            Button {
                                showAddToPlaylistSheet = true
                            } label: {
                                Label("Add to Playlist", systemImage: "music.note.list")
                            }

                            Button {
                                enqueueEpisode(playNext: true)
                            } label: {
                                Label("Play Next", systemImage: "text.insert")
                            }

                            if isResumable {
                                Button {
                                    playEpisode(startAt: 0)
                                    dismiss()
                                } label: {
                                    Label("Play from Beginning", systemImage: "backward.end.fill")
                                }
                            }

                            Divider()

                            Button {
                                openPodcast()
                            } label: {
                                Label("All Episodes of \(target.title)", systemImage: "radio.fill")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                        }
                        .accessibilityLabel("More Options")
                        .accessibilityIdentifier("helvet.episodeDetail.more")
                    }
                }
            }
            .sheet(isPresented: $showAddToPlaylistSheet) {
                AddToPlaylistSheet(
                    episodeGuid: episode.guid,
                    episodeTitle: episode.title,
                    podcastId: target.podcastId,
                    podcastTitle: target.title,
                    podcastArtworkUrl: target.artworkUrl,
                    feedUrl: target.feedUrl,
                    enclosureUrl: episode.enclosure_url,
                    durationSecs: episode.duration_secs
                )
            }
            .sheet(isPresented: $showShareSheet) {
                ShareLinksSheet(target: shareTarget)
            }
            .onAppear {
                if let entry = journalEntries.first(where: { $0.episodeGuid == episode.guid }) {
                    let entrySkipped = entry.isSkipped || entry.completionType == "skipped"
                    isSkipped = entrySkipped
                    isPlayed = !entrySkipped && entry.completionType == "finished"
                }
            }
        }
    }

    // MARK: - Editorial Header

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 14) {
            Button {
                openPodcast()
            } label: {
                AsyncArtworkView(urlString: target.artworkUrl, size: 84, cornerRadius: 18)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View \(target.title)")

            VStack(alignment: .leading, spacing: 6) {
                Button {
                    openPodcast()
                } label: {
                    HStack(spacing: 4) {
                        Text(target.title)
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(HelvetTheme.accent)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(HelvetTheme.inkTertiary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("helvet.episodeDetail.podcastLink")

                Text(episode.title)
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)

                metadataLine
            }
        }
    }

    private var metadataLine: some View {
        HStack(spacing: 6) {
            if let pub = episode.pub_date, let date = SyncManager.parseServerDate(pub) {
                Text(date.formatted(date: .abbreviated, time: .omitted))
                    .monospacedDigit()
            }

            if let dur = episode.durationSecs {
                if episode.pub_date != nil {
                    Text("·")
                        .foregroundStyle(HelvetTheme.inkTertiary)
                }
                Text(formatTime(seconds: dur))
                    .monospacedDigit()
            }

            if isPlayed && !isSkipped {
                Text("·")
                    .foregroundStyle(HelvetTheme.inkTertiary)
                HStack(spacing: 4) {
                    MicroDot(HelvetTheme.positive, size: 5)
                    Text("Played")
                        .foregroundStyle(HelvetTheme.positive)
                }
            } else if isSkipped {
                Text("·")
                    .foregroundStyle(HelvetTheme.inkTertiary)
                HStack(spacing: 4) {
                    MicroDot(HelvetTheme.warning, size: 5)
                    Text("Skipped")
                        .foregroundStyle(HelvetTheme.warning)
                }
            }

            if isDownloaded {
                Text("·")
                    .foregroundStyle(HelvetTheme.inkTertiary)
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
        .minimumScaleFactor(0.85)
    }

    // MARK: - Progress & Hero Playback CTA

    private var playbackSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isResumable, let fraction = progressFraction {
                VStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(HelvetTheme.surface)
                            Capsule()
                                .fill(HelvetTheme.accent)
                                .frame(width: max(4, geo.size.width * CGFloat(fraction)))
                        }
                    }
                    .frame(height: 4)

                    HStack {
                        Text("\(formatTime(seconds: Int(currentProgress))) played")
                            .foregroundStyle(HelvetTheme.accent)
                        Spacer()
                        if let rem = remainingSecs {
                            Text("\(formatTime(seconds: rem)) left")
                                .foregroundStyle(HelvetTheme.inkTertiary)
                        }
                    }
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                }
            }

            HStack(spacing: 10) {
                Button {
                    if isCurrentlyPlaying {
                        audioManager.pause()
                    } else if isResumable {
                        playEpisode(startAt: currentProgress)
                        dismiss()
                    } else {
                        playEpisode(startAt: 0)
                        dismiss()
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: isCurrentlyPlaying ? "pause.fill" : "play.fill")
                            .font(.subheadline.weight(.bold))
                        Text(primaryPlaybackLabel)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.polarPrimary)
                .accessibilityIdentifier("helvet.episodeDetail.play")

                if isResumable && !isCurrentlyPlaying {
                    Button {
                        playEpisode(startAt: 0)
                        dismiss()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                            .frame(width: HelvetTheme.primaryButtonHeight, height: HelvetTheme.primaryButtonHeight)
                            .background(HelvetTheme.surface, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play from Beginning")
                    .accessibilityIdentifier("helvet.episodeDetail.restart")
                }
            }
        }
    }

    private var primaryPlaybackLabel: String {
        if isCurrentlyPlaying { return "Pause" }
        if isResumable { return "Resume" }
        return "Play Episode"
    }

    // MARK: - Unified 4-Item Tactile Action Grid (Rounded-Square Tiles)

    private var quickActionsBar: some View {
        HStack(spacing: 10) {
            // 1. Queue (Smart Menu: Play Next + Add/Remove Queue + Add to Playlist)
            Menu {
                Button {
                    enqueueEpisode(playNext: true)
                } label: {
                    Label("Play Next", systemImage: "text.insert")
                }

                if isQueued {
                    Button(role: .destructive) {
                        toggleQueue()
                    } label: {
                        Label("Remove from Queue", systemImage: "minus.circle")
                    }
                } else {
                    Button {
                        enqueueEpisode(playNext: false)
                    } label: {
                        Label("Add to End of Queue", systemImage: "text.append")
                    }
                }

                Divider()

                Button {
                    showAddToPlaylistSheet = true
                } label: {
                    Label("Add to Playlist", systemImage: "music.note.list")
                }
            } label: {
                quickActionTile(
                    icon: isQueued ? "checkmark" : "text.badge.plus",
                    title: isQueued ? "Queued" : "Queue",
                    isActive: isQueued,
                    activeColor: HelvetTheme.accent
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("helvet.episodeDetail.queue")

            // 2. Download / Offline
            Button {
                toggleDownload()
            } label: {
                if let state = downloadManager.downloadStates[episode.guid],
                   case .downloading(let pct) = state {
                    VStack(spacing: 6) {
                        ProgressView()
                            .tint(HelvetTheme.inkPrimary)
                            .scaleEffect(0.85)
                            .frame(height: 20)
                        Text("\(Int(pct * 100))%")
                            .font(.system(.caption2, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(HelvetTheme.inkSecondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(
                        HelvetTheme.surface,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                } else {
                    quickActionTile(
                        icon: isDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle",
                        title: isDownloaded ? "Offline" : "Download",
                        isActive: isDownloaded,
                        activeColor: HelvetTheme.positive
                    )
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("helvet.episodeDetail.download")

            // 3. Mark Played / Unplayed
            Button {
                toggleListened()
            } label: {
                quickActionTile(
                    icon: (isPlayed && !isSkipped) ? "checkmark.circle.fill" : "checkmark.circle",
                    title: "Played",
                    isActive: isPlayed && !isSkipped,
                    activeColor: HelvetTheme.positive
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel((isPlayed && !isSkipped) ? "Mark as unplayed" : "Mark as played")
            .accessibilityIdentifier("helvet.episodeDetail.played")

            // 4. Skip / Unskip
            Button {
                toggleSkip()
            } label: {
                quickActionTile(
                    icon: isSkipped ? "arrow.uturn.backward" : "slash.circle",
                    title: isSkipped ? "Unskip" : "Skip",
                    isActive: isSkipped,
                    activeColor: HelvetTheme.warning
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("helvet.episodeDetail.skip")
        }
    }

    private func quickActionTile(
        icon: String,
        title: String,
        isActive: Bool,
        activeColor: Color
    ) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isActive ? activeColor : HelvetTheme.inkPrimary)
                .frame(height: 20)
            Text(title)
                .font(.system(.caption2, design: .rounded, weight: .semibold))
                .foregroundStyle(isActive ? activeColor : HelvetTheme.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(
            isActive ? activeColor.opacity(0.14) : HelvetTheme.surface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Episode Notes

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Episode Notes")
                .font(.system(.headline, design: .rounded, weight: .bold))
                .foregroundStyle(HelvetTheme.inkPrimary)

            if !cleanedDescription.isEmpty {
                Text(cleanedDescription)
                    .font(.subheadline)
                    .lineSpacing(5)
                    .foregroundStyle(HelvetTheme.inkSecondary)
                    .textSelection(.enabled)
            } else {
                Text("No description available for this episode.")
                    .font(.subheadline)
                    .foregroundStyle(HelvetTheme.inkTertiary)
            }
        }
    }

    // MARK: - Actions

    private func openPodcast() {
        onOpenPodcast?(target)
        dismiss()
    }

    private func makePlayable() -> PlayableEpisode {
        PlayableEpisode(
            podcastId: target.podcastId ?? 0,
            podcastTitle: target.title,
            podcastArtworkUrl: target.artworkUrl,
            episodeGuid: episode.guid,
            episodeTitle: episode.title,
            enclosureUrl: episode.enclosure_url ?? "",
            durationSecs: episode.durationSecs,
            feedUrl: target.feedUrl,
            episodeLink: episode.link
        )
    }

    private func playEpisode(startAt: Double = -1) {
        guard let enc = episode.enclosure_url, !enc.isEmpty else { return }
        let playable = makePlayable()
        audioManager.play(episode: playable, startAt: startAt, source: .standalone)

        if (target.podcastId ?? 0) <= 0, let feed = target.feedUrl, !feed.isEmpty {
            Task { @MainActor in
                let newId = await QueueManager.shared.ensurePodcastId(
                    podcastId: 0,
                    feedUrl: feed,
                    title: target.title,
                    artworkUrl: target.artworkUrl,
                    modelContext: modelContext
                )
                if newId > 0 {
                    audioManager.updateCurrentEpisodePodcastId(newId)
                }
            }
        }
    }

    private func toggleDownload() {
        if downloadManager.isDownloaded(guid: episode.guid) {
            downloadManager.deleteDownload(guid: episode.guid)
        } else if let enc = episode.enclosure_url, !enc.isEmpty {
            downloadManager.startDownload(guid: episode.guid, urlString: enc)
        }
    }

    private func enqueueEpisode(playNext: Bool) {
        guard let enc = episode.enclosure_url, !enc.isEmpty else { return }
        QueueManager.shared.addToQueue(episode: makePlayable(), playNext: playNext, modelContext: modelContext)
    }

    private func toggleQueue() {
        if isQueued {
            QueueManager.shared.remove(episodeGuid: episode.guid, modelContext: modelContext)
        } else {
            enqueueEpisode(playNext: false)
        }
    }

    private func toggleListened() {
        isPlayed.toggle()
        if isPlayed {
            isSkipped = false
            audioManager.clearSavedProgress(for: episode.guid)
            SyncManager.shared.recordPlaybackFinished(
                episode: makePlayable(),
                timeListened: Double(episode.durationSecs ?? 0),
                completionType: "finished",
                modelContext: modelContext
            )
        } else {
            let epGuid = episode.guid
            let jDesc = FetchDescriptor<JournalEntryItem>(predicate: #Predicate { $0.episodeGuid == epGuid })
            if let entries = try? modelContext.fetch(jDesc) {
                for item in entries { modelContext.delete(item) }
                try? modelContext.save()
            }
        }
    }

    private func toggleSkip() {
        isSkipped.toggle()
        if isSkipped {
            isPlayed = false
            SyncManager.shared.skipEpisode(
                episode: makePlayable(),
                modelContext: modelContext
            )
        } else {
            SyncManager.shared.unskipEpisode(
                podcastId: target.podcastId,
                feedUrl: target.feedUrl,
                podcastTitle: target.title,
                podcastArtworkUrl: target.artworkUrl,
                episodeGuid: episode.guid,
                modelContext: modelContext
            )
        }
    }
}
