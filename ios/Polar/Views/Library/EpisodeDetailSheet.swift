import SwiftUI
import SwiftData

public struct EpisodeDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    public let target: PodcastTarget
    public let episode: APIEpisode
    private let cleanedDescription: String

    @Query(sort: \QueueEpisodeItem.position) private var queueItems: [QueueEpisodeItem]
    @Query private var journalEntries: [JournalEntryItem]

    @Bindable var audioManager = AudioManager.shared
    @Bindable var downloadManager = DownloadManager.shared

    @State private var isSkipped: Bool
    @State private var isPlayed: Bool
    @State private var showAddToPlaylistSheet: Bool = false
    @State private var showShareSheet: Bool = false

    public init(podcast: PodcastItem, episode: APIEpisode) {
        self.init(target: PodcastTarget(podcast: podcast), episode: episode)
    }

    public init(target: PodcastTarget, episode: APIEpisode) {
        self.target = target
        self.episode = episode
        let rawDesc = episode.description ?? ""
        self.cleanedDescription = rawDesc
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression, range: nil)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self._isSkipped = State(initialValue: episode.skipped)
        self._isPlayed = State(initialValue: episode.played)
    }

    private var isQueued: Bool {
        queueItems.contains(where: { $0.episodeGuid == episode.guid })
    }

    private var isCurrentPlaying: Bool {
        audioManager.currentEpisode?.episodeGuid == episode.guid
    }

    private var currentProgress: Double {
        if let local = audioManager.getSavedProgress(for: episode.guid), local > 0 {
            return local
        }
        return Double(episode.progressSecs)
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
                BrandTheme.bgPrimary.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // Header: Artwork + Titles (Tappable to View Parent Podcast — works even when unsubscribed!)
                        NavigationLink(destination: PodcastDetailView(target: target)) {
                            HStack(alignment: .top, spacing: 14) {
                                AsyncArtworkView(urlString: target.artworkUrl, size: 78, cornerRadius: 18)

                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 4) {
                                        Text(target.title)
                                            .font(.system(.caption, design: .rounded, weight: .semibold))
                                            .foregroundStyle(HelvetTheme.accent)
                                            .lineLimit(1)
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(HelvetTheme.inkTertiary)
                                    }

                                    Text(episode.title)
                                        .font(.system(.title3, design: .rounded, weight: .bold))
                                        .foregroundStyle(HelvetTheme.inkPrimary)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        // Metadata Pills (Borderless Warm Stone)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                if let dur = episode.durationSecs {
                                    Label(formatTime(seconds: dur), systemImage: "clock.fill")
                                        .font(.system(.caption, design: .rounded, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(HelvetTheme.inkSecondary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(HelvetTheme.surface, in: Capsule())
                                }

                                if let pub = episode.pub_date, let date = SyncManager.parseServerDate(pub) {
                                    Label(date.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
                                        .font(.system(.caption, design: .rounded, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(HelvetTheme.inkSecondary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(HelvetTheme.surface, in: Capsule())
                                }

                                if isPlayed && !isSkipped {
                                    HelvetStatusPill("Listened", kind: .positive)
                                } else if isSkipped {
                                    HelvetStatusPill("Skipped", kind: .warning)
                                }

                                if downloadManager.isDownloaded(guid: episode.guid) {
                                    HelvetStatusPill("Offline", kind: .positive)
                                }
                            }
                        }

                        // Primary Playback Action Buttons (Full-Pill Capsule)
                        let savedProgress = currentProgress
                        if savedProgress > 10 && !(isPlayed || isSkipped) {
                            HStack(spacing: 10) {
                                Button {
                                    playEpisode(startAt: savedProgress)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "play.fill")
                                            .font(.subheadline.weight(.bold))
                                        Text("Resume (\(formatTime(seconds: Int(savedProgress))))")
                                            .monospacedDigit()
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.polarPrimary)

                                Button {
                                    playEpisode(startAt: 0)
                                    dismiss()
                                } label: {
                                    Label("Start", systemImage: "backward.end.fill")
                                }
                                .buttonStyle(.polarSecondary)
                            }
                        } else {
                            Button {
                                playEpisode(startAt: 0)
                                dismiss()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "play.fill")
                                        .font(.subheadline.weight(.bold))
                                    Text("Play Episode")
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.polarPrimary)
                        }

                        // Queue Controls: Play Next & Add/Remove Queue
                        HStack(spacing: 10) {
                            Button {
                                enqueueEpisode(playNext: true)
                            } label: {
                                Label("Play Next", systemImage: "text.insert")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.polarSecondary)

                            Button {
                                toggleQueue()
                            } label: {
                                Label(isQueued ? "In Queue" : "Add to Queue", systemImage: isQueued ? "checkmark.circle.fill" : "plus.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.polarSecondary)
                        }

                        // Secondary Actions: Listened, Download, Skip
                        HStack(spacing: 8) {
                            Button {
                                toggleListened()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: isPlayed ? "checkmark.circle.fill" : "checkmark.circle")
                                        .foregroundStyle(isPlayed ? HelvetTheme.positive : HelvetTheme.inkPrimary)
                                    Text(isPlayed ? "Listened" : "Listen")
                                }
                                .font(.system(.caption, design: .rounded, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(HelvetTheme.surface, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            Button {
                                toggleDownload()
                            } label: {
                                HStack(spacing: 5) {
                                    if let state = downloadManager.downloadStates[episode.guid], case .downloading(let pct) = state {
                                        ProgressView()
                                            .tint(HelvetTheme.inkPrimary)
                                            .scaleEffect(0.6)
                                        Text("\(Int(pct * 100))%")
                                            .monospacedDigit()
                                    } else {
                                        Image(systemName: downloadManager.isDownloaded(guid: episode.guid) ? "arrow.down.circle.fill" : "arrow.down.circle")
                                            .foregroundStyle(downloadManager.isDownloaded(guid: episode.guid) ? HelvetTheme.positive : HelvetTheme.inkPrimary)
                                        Text(downloadManager.isDownloaded(guid: episode.guid) ? "Offline" : "Download")
                                    }
                                }
                                .font(.system(.caption, design: .rounded, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(HelvetTheme.surface, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            Button {
                                toggleSkip()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: isSkipped ? "arrow.uturn.backward" : "slash.circle.fill")
                                        .foregroundStyle(isSkipped ? HelvetTheme.accent : HelvetTheme.warning)
                                    Text(isSkipped ? "Unskip" : "Skip")
                                }
                                .font(.system(.caption, design: .rounded, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(HelvetTheme.surface, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        // Playlist & Share Row
                        HStack(spacing: 10) {
                            Button {
                                showAddToPlaylistSheet = true
                            } label: {
                                Label("Add to Playlist", systemImage: "music.note.list")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.polarSecondary)

                            Button {
                                showShareSheet = true
                            } label: {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.polarSecondary)
                        }

                        // Go to Podcast
                        NavigationLink(destination: PodcastDetailView(target: target)) {
                            HStack(spacing: 10) {
                                Image(systemName: "radio.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HelvetTheme.inkPrimary)

                                Text("All Episodes of \(target.title)")
                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                    .foregroundStyle(HelvetTheme.inkPrimary)
                                    .lineLimit(1)

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .polarCard(cornerRadius: HelvetTheme.radiusCard)
                        }
                        .buttonStyle(.plain)

                        // Episode Description (No uppercase kicker)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Episode Notes")
                                .font(.system(.headline, design: .rounded, weight: .bold))
                                .foregroundStyle(HelvetTheme.inkPrimary)

                            if !cleanedDescription.isEmpty {
                                Text(cleanedDescription)
                                    .font(.subheadline)
                                    .lineSpacing(4)
                                    .foregroundStyle(HelvetTheme.inkSecondary)
                            } else {
                                Text("No description available for this episode.")
                                    .font(.subheadline)
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(20)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("Episode Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .foregroundStyle(HelvetTheme.inkPrimary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showShareSheet = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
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
