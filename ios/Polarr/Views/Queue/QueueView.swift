import SwiftUI
import SwiftData

public struct QueueView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \QueueEpisodeItem.position) private var queueItems: [QueueEpisodeItem]
    @Query private var allPodcasts: [PodcastItem]

    @Bindable var audioManager = AudioManager.shared
    @Bindable var syncManager = SyncManager.shared

    @State private var shareTarget: ShareTarget? = nil

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                BrandTheme.bgPrimary.ignoresSafeArea()

                if queueItems.isEmpty {
                    emptyQueueView
                } else {
                    List {
                        ForEach(queueItems) { item in
                            queueRow(item)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        }
                        .onMove(perform: moveItems)
                        .onDelete(perform: deleteItems)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .padding(.bottom, 90)
                }
            }
            .navigationTitle("Up Next")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !queueItems.isEmpty {
                        EditButton()
                            .foregroundStyle(BrandTheme.cyan)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !queueItems.isEmpty {
                        Button("Clear") {
                            QueueManager.shared.clear(modelContext: modelContext)
                        }
                        .foregroundStyle(BrandTheme.rose)
                    }
                }
            }
            .sheet(item: $shareTarget) { target in
                ShareLinksSheet(target: target)
            }
            .onAppear {
                QueueManager.shared.pruneCompletedEpisodes(modelContext: modelContext)
            }
        }
    }

    private func podcastTarget(for item: QueueEpisodeItem) -> PodcastTarget {
        if let pod = allPodcasts.first(where: { $0.id == item.podcastId }) {
            return PodcastTarget(podcast: pod)
        }
        return PodcastTarget(
            podcastId: item.podcastId,
            title: item.podcastTitle,
            artworkUrl: item.podcastArtworkUrl
        )
    }

    private func queueRow(_ item: QueueEpisodeItem) -> some View {
        let isCurrent = audioManager.currentEpisode?.episodeGuid == item.episodeGuid
        let matchingPod = allPodcasts.first(where: { $0.id == item.podcastId })
        let podTarget = podcastTarget(for: item)
        let savedProg = audioManager.getSavedProgress(for: item.episodeGuid) ?? Double(item.progressSecs)
        let hasProgress = savedProg > 10

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                NavigationLink(destination: PodcastDetailView(target: podTarget)) {
                    AsyncArtworkView(urlString: item.podcastArtworkUrl, size: 48, cornerRadius: 10)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.episodeTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isCurrent ? BrandTheme.cyan : BrandTheme.textPrimary)
                        .lineLimit(1)

                    NavigationLink(destination: PodcastDetailView(target: podTarget)) {
                        HStack(spacing: 3) {
                            Text(item.podcastTitle)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(BrandTheme.textSecondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(BrandTheme.textMuted)
                        }
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 8) {
                        if hasProgress, let dur = item.durationSecs, dur > 0 {
                            let remaining = max(0, dur - Int(savedProg))
                            Text("\(formatTime(seconds: remaining)) left")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(BrandTheme.cyan)
                            Text("• \(formatTime(seconds: Int(savedProg))) / \(formatTime(seconds: dur))")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(BrandTheme.textMuted)
                        } else if hasProgress {
                            Text("Resume at \(formatTime(seconds: Int(savedProg)))")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(BrandTheme.cyan)
                        } else if let dur = item.durationSecs {
                            Text(formatTime(seconds: dur))
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(BrandTheme.textMuted)
                        }
                    }
                }

                Spacer()

                if isCurrent {
                    Button {
                        audioManager.togglePlayPause()
                    } label: {
                        Image(systemName: audioManager.isPlaying ? "waveform" : "pause.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(BrandTheme.cyan)
                            .symbolEffect(.variableColor.iterative, isActive: audioManager.isPlaying)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        QueueManager.shared.playQueuedItem(item, modelContext: modelContext)
                    } label: {
                        Image(systemName: "play.circle")
                            .font(.system(size: 24))
                            .foregroundStyle(BrandTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Progress bar on partially played queue items
            if hasProgress, let dur = item.durationSecs, dur > 0 {
                let ratio = min(1.0, max(0.0, savedProg / Double(dur)))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(BrandTheme.cyan).frame(width: geo.size.width * CGFloat(ratio))
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(12)
        .polarrCard(cornerRadius: 14)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isCurrent ? BrandTheme.cyan.opacity(0.6) : Color.clear, lineWidth: 1.5)
        )
        .contextMenu {
            NavigationLink(destination: PodcastDetailView(target: podTarget)) {
                Label("View Podcast (\(item.podcastTitle))", systemImage: "radio")
            }

            Button {
                QueueManager.shared.playQueuedItem(item, modelContext: modelContext)
            } label: {
                Label(hasProgress ? "Resume Now" : "Play Now", systemImage: "play.fill")
            }

            Button {
                QueueManager.shared.moveToTop(episodeGuid: item.episodeGuid, modelContext: modelContext)
            } label: {
                Label("Move to Top", systemImage: "arrow.up.to.line")
            }

            Button {
                shareTarget = ShareTarget(
                    podcastId: item.podcastId,
                    feedUrl: matchingPod?.feedUrl,
                    podcastTitle: item.podcastTitle,
                    artworkUrl: item.podcastArtworkUrl,
                    episodeGuid: item.episodeGuid,
                    episodeTitle: item.episodeTitle
                )
            } label: {
                Label("Share Episode", systemImage: "square.and.arrow.up")
            }

            Divider()

            Button(role: .destructive) {
                QueueManager.shared.remove(episodeGuid: item.episodeGuid, modelContext: modelContext)
            } label: {
                Label("Remove from Queue", systemImage: "trash")
            }
        }
    }

    private var emptyQueueView: some View {
        VStack(spacing: 16) {
            Image(systemName: "list.bullet.rectangle.portrait")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(BrandTheme.textMuted)

            Text("Queue is Empty")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(BrandTheme.textPrimary)

            Text("Add episodes from your Inbox, Subscriptions, or Search to build your listening session.")
                .font(.system(size: 14))
                .foregroundStyle(BrandTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }

    private func moveItems(from source: IndexSet, to destination: Int) {
        var items = queueItems
        items.move(fromOffsets: source, toOffset: destination)
        QueueManager.shared.reorder(orderedItems: items, modelContext: modelContext)
    }

    private func deleteItems(at offsets: IndexSet) {
        let guids = offsets.map { queueItems[$0].episodeGuid }
        for guid in guids {
            QueueManager.shared.remove(episodeGuid: guid, modelContext: modelContext)
        }
    }
}
