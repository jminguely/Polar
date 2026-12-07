import SwiftUI
import SwiftData

public struct QueueView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \QueueEpisodeItem.position) private var queueItems: [QueueEpisodeItem]
    @Query private var allPodcasts: [PodcastItem]

    @Bindable var audioManager = AudioManager.shared
    @Bindable var syncManager = SyncManager.shared

    @State private var shareTarget: ShareTarget? = nil
    @State private var selectedPodcastTarget: PodcastTarget? = nil

    public init() {}

    private var totalRemainingSecs: Int {
        queueItems.reduce(0) { sum, item in
            let dur = item.durationSecs ?? 0
            let prog = Int(audioManager.getSavedProgress(for: item.episodeGuid) ?? Double(item.progressSecs))
            return sum + max(0, dur - (prog > 10 ? prog : 0))
        }
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                BrandTheme.bgPrimary.ignoresSafeArea()

                if queueItems.isEmpty {
                    emptyQueueView
                } else {
                    List {
                        queueSummaryHeader
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

                        ForEach(queueItems) { item in
                            queueRow(item)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        }
                        .onMove(perform: moveItems)
                        .onDelete(perform: deleteItems)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .contentMargins(.bottom, 96, for: .scrollContent)
                }
            }
            .navigationTitle("Up Next")
            .navigationDestination(item: $selectedPodcastTarget) { target in
                PodcastDetailView(target: target)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !queueItems.isEmpty {
                        EditButton()
                            .foregroundStyle(HelvetTheme.accent)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !queueItems.isEmpty {
                        Button("Clear") {
                            QueueManager.shared.clear(modelContext: modelContext)
                        }
                        .foregroundStyle(HelvetTheme.critical)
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

    private var queueSummaryHeader: some View {
        HStack(spacing: 6) {
            Text("\(queueItems.count) \(queueItems.count == 1 ? "episode" : "episodes")")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(HelvetTheme.inkTertiary)

            if totalRemainingSecs > 0 {
                Text("·")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(HelvetTheme.inkTertiary)

                Text("\(formatTotalDuration(seconds: totalRemainingSecs)) remaining")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(HelvetTheme.inkTertiary)
            }

            Spacer()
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

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Button {
                    selectedPodcastTarget = podTarget
                } label: {
                    AsyncArtworkView(urlString: item.podcastArtworkUrl, size: 52, cornerRadius: 10)
                }
                .buttonStyle(.plain)

                Button {
                    selectedPodcastTarget = podTarget
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.episodeTitle)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(isCurrent ? HelvetTheme.accent : HelvetTheme.inkPrimary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)

                        Text(item.podcastTitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(HelvetTheme.inkSecondary)
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            if hasProgress, let dur = item.durationSecs, dur > 0 {
                                let remaining = max(0, dur - Int(savedProg))
                                Text("\(formatTime(seconds: remaining)) left")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(HelvetTheme.accent)
                                Text("·")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                                Text("\(formatTime(seconds: Int(savedProg))) / \(formatTime(seconds: dur))")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                            } else if hasProgress {
                                Text("Resume at \(formatTime(seconds: Int(savedProg)))")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(HelvetTheme.accent)
                            } else if let dur = item.durationSecs {
                                Text(formatTime(seconds: dur))
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                            }
                        }
                        .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isCurrent {
                    Button {
                        audioManager.togglePlayPause()
                    } label: {
                        Image(systemName: audioManager.isPlaying ? "waveform" : "pause.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(HelvetTheme.accent)
                            .symbolEffect(.variableColor.iterative, isActive: audioManager.isPlaying)
                            .frame(width: 36, height: 36)
                            .background(HelvetTheme.accent.opacity(0.14))
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .stroke(HelvetTheme.accent.opacity(0.35), lineWidth: HelvetTheme.hairlineWidth)
                            )
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(audioManager.isPlaying ? "Pause" : "Resume")
                } else {
                    Button {
                        QueueManager.shared.playQueuedItem(item, modelContext: modelContext)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                            .offset(x: 1)
                            .frame(width: 36, height: 36)
                            .background(HelvetTheme.surfaceSubtle)
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
                            )
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play \(item.episodeTitle)")
                }
            }

            // Progress bar on partially played queue items
            if hasProgress, let dur = item.durationSecs, dur > 0 {
                let ratio = min(1.0, max(0.0, savedProg / Double(dur)))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(HelvetTheme.surfaceSubtle)
                        Capsule().fill(HelvetTheme.accent).frame(width: geo.size.width * CGFloat(ratio))
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(12)
        .polarCard(cornerRadius: 14)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isCurrent ? HelvetTheme.accent.opacity(0.55) : Color.clear, lineWidth: 1.5)
        )
        .contextMenu {
            Button {
                selectedPodcastTarget = podTarget
            } label: {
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

    private func formatTotalDuration(seconds: Int) -> String {
        let hrs = seconds / 3600
        let mins = (seconds % 3600) / 60
        if hrs > 0 {
            return "\(hrs)h \(mins)m"
        }
        return "\(max(1, mins))m"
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
