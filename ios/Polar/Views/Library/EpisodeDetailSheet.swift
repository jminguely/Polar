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
                            HStack(alignment: .top, spacing: 16) {
                                AsyncArtworkView(urlString: target.artworkUrl, size: 84, cornerRadius: 16)
                                    .shadow(color: BrandTheme.cyan.opacity(0.2), radius: 10, x: 0, y: 4)

                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 4) {
                                        Text(target.title)
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(BrandTheme.cyan)
                                            .lineLimit(1)
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(BrandTheme.cyan.opacity(0.8))
                                    }

                                    Text(episode.title)
                                        .font(.system(size: 17, weight: .bold))
                                        .foregroundStyle(BrandTheme.textPrimary)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        // Metadata Badges
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                if let dur = episode.durationSecs {
                                    Label(formatTime(seconds: dur), systemImage: "clock")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(BrandTheme.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(BrandTheme.bgSecondary)
                                        .clipShape(Capsule())
                                }

                                if let pub = episode.pub_date, let date = SyncManager.parseServerDate(pub) {
                                    Label(date.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(BrandTheme.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(BrandTheme.bgSecondary)
                                        .clipShape(Capsule())
                                }

                                if isPlayed && !isSkipped {
                                    Label("Listened", systemImage: "checkmark.circle.fill")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(BrandTheme.emerald)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(BrandTheme.emerald.opacity(0.12))
                                        .clipShape(Capsule())
                                } else if isSkipped {
                                    Label("Skipped", systemImage: "slash.circle.fill")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(BrandTheme.amber)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(BrandTheme.amber.opacity(0.15))
                                        .clipShape(Capsule())
                                }

                                if downloadManager.isDownloaded(guid: episode.guid) {
                                    Label("Downloaded", systemImage: "arrow.down.circle.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(BrandTheme.cyan)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(BrandTheme.cyan.opacity(0.15))
                                        .clipShape(Capsule())
                                }
                            }
                        }

                        // Playback Action Buttons (Resume vs Play from Start)
                        let savedProgress = currentProgress
                        if savedProgress > 10 && !(isPlayed || isSkipped) {
                            HStack(spacing: 10) {
                                Button {
                                    playEpisode(startAt: savedProgress)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 13, weight: .bold))
                                        Text("Resume (\(formatTime(seconds: Int(savedProgress))))")
                                            .font(.system(size: 14, weight: .semibold))
                                            .monospacedDigit()
                                    }
                                    .foregroundStyle(HelvetTheme.accentOnFill)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(HelvetTheme.accentFill)
                                    .clipShape(Capsule())
                                }

                                Button {
                                    playEpisode(startAt: 0)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "backward.end.fill")
                                            .font(.system(size: 12, weight: .bold))
                                        Text("From Start")
                                            .font(.system(size: 13, weight: .semibold))
                                    }
                                    .foregroundStyle(BrandTheme.textPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                                    .background(BrandTheme.bgCard)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule().stroke(BrandTheme.border, lineWidth: 1)
                                    )
                                }
                            }
                        } else {
                            Button {
                                playEpisode(startAt: 0)
                                dismiss()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 13, weight: .bold))
                                    Text("Play")
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .foregroundStyle(HelvetTheme.accentOnFill)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(HelvetTheme.accentFill)
                                .clipShape(Capsule())
                            }
                        }

                        // Queue Controls: Play Next & Add/Remove Queue
                        HStack(spacing: 10) {
                            Button {
                                enqueueEpisode(playNext: true)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "text.insert")
                                        .font(.system(size: 12, weight: .bold))
                                    Text("Play Next")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundStyle(BrandTheme.cyan)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(BrandTheme.bgCard)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(BrandTheme.cyan.opacity(0.4), lineWidth: 1)
                                )
                            }

                            Button {
                                toggleQueue()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isQueued ? "checkmark" : "plus")
                                        .font(.system(size: 12, weight: .bold))
                                    Text(isQueued ? "In Queue" : "Add to Queue")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundStyle(isQueued ? BrandTheme.emerald : BrandTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(BrandTheme.bgCard)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(isQueued ? BrandTheme.emerald.opacity(0.5) : BrandTheme.border, lineWidth: 1)
                                )
                            }
                        }

                        // Secondary Actions: Listened, Download, Skip, Playlist
                        HStack(spacing: 8) {
                            Button {
                                toggleListened()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: isPlayed ? "checkmark.circle.fill" : "checkmark.circle")
                                        .font(.system(size: 11, weight: .bold))
                                    Text(isPlayed ? "Listened" : "Listen")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(isPlayed ? BrandTheme.emerald : BrandTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(BrandTheme.bgCard)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(isPlayed ? BrandTheme.emerald.opacity(0.5) : BrandTheme.border, lineWidth: 1)
                                )
                            }

                            Button {
                                toggleDownload()
                            } label: {
                                HStack(spacing: 4) {
                                    if let state = downloadManager.downloadStates[episode.guid], case .downloading(let pct) = state {
                                        ProgressView()
                                            .tint(BrandTheme.cyan)
                                            .scaleEffect(0.6)
                                        Text("\(Int(pct * 100))%")
                                            .font(.system(size: 11, weight: .bold))
                                    } else {
                                        Image(systemName: downloadManager.isDownloaded(guid: episode.guid) ? "arrow.down.circle.fill" : "arrow.down.circle")
                                            .font(.system(size: 11, weight: .bold))
                                        Text(downloadManager.isDownloaded(guid: episode.guid) ? "Offline" : "Download")
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                }
                                .foregroundStyle(downloadManager.isDownloaded(guid: episode.guid) ? BrandTheme.emerald : BrandTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(BrandTheme.bgCard)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(BrandTheme.border, lineWidth: 1)
                                )
                            }

                            Button {
                                toggleSkip()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: isSkipped ? "arrow.uturn.backward" : "slash.circle")
                                        .font(.system(size: 11, weight: .bold))
                                    Text(isSkipped ? "Unskip" : "Skip")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(isSkipped ? BrandTheme.cyan : BrandTheme.amber)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(BrandTheme.bgCard)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(BrandTheme.border, lineWidth: 1)
                                )
                            }
                        }

                        // Playlist & Share Row
                        HStack(spacing: 10) {
                            Button {
                                showAddToPlaylistSheet = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "music.note.list")
                                        .font(.system(size: 13, weight: .bold))
                                    Text("Add to Playlist")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundStyle(HelvetTheme.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(HelvetTheme.surface)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(BrandTheme.border, lineWidth: 1)
                                )
                            }

                            Button {
                                showShareSheet = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 13, weight: .bold))
                                    Text("Share")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundStyle(BrandTheme.cyan)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(BrandTheme.bgCard)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(BrandTheme.border, lineWidth: 1)
                                )
                            }
                        }

                        // Go to Podcast
                        NavigationLink(destination: PodcastDetailView(target: target)) {
                            HStack(spacing: 10) {
                                Image(systemName: "radio")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(BrandTheme.cyan)

                                Text("View All Episodes of \(target.title)")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(BrandTheme.textPrimary)
                                    .lineLimit(1)

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(BrandTheme.cyan.opacity(0.8))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(BrandTheme.bgSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)

                        Divider().background(BrandTheme.border)

                        // Episode Description
                        VStack(alignment: .leading, spacing: 8) {
                            Text("EPISODE DESCRIPTION")
                                .font(.system(size: 11, weight: .bold))
                                .tracking(1.2)
                                .foregroundStyle(BrandTheme.textMuted)

                            if !cleanedDescription.isEmpty {
                                Text(cleanedDescription)
                                    .font(.system(size: 14, weight: .regular))
                                    .lineSpacing(4)
                                    .foregroundStyle(BrandTheme.textPrimary)
                            } else {
                                Text("No description available for this episode.")
                                    .font(.system(size: 14))
                                    .foregroundStyle(BrandTheme.textMuted)
                            }
                        }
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
                    .foregroundStyle(BrandTheme.cyan)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showShareSheet = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BrandTheme.cyan)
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
