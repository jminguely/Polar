import SwiftUI
import SwiftData

public struct QueueView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \QueueEpisodeItem.position) private var queueItems: [QueueEpisodeItem]
    @Query private var allPodcasts: [PodcastItem]

    @Bindable var audioManager = AudioManager.shared
    @Bindable var syncManager = SyncManager.shared

    @State private var editMode: EditMode = .inactive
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
            VStack(spacing: 0) {
                HelvetRootHeader("Up Next") {
                    if !queueItems.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                editMode = editMode == .active ? .inactive : .active
                            }
                        } label: {
                            Text(editMode == .active ? "Done" : "Reorder")
                                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                .foregroundStyle(editMode == .active ? HelvetTheme.accent : HelvetTheme.inkPrimary)
                                .padding(.horizontal, 14)
                                .frame(height: 40)
                                .background(HelvetTheme.surface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("helvet.queue.reorder")

                        Button {
                            QueueManager.shared.clear(modelContext: modelContext)
                        } label: {
                            Image(systemName: "trash.fill")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(HelvetTheme.critical)
                        }
                        .buttonStyle(.polarIcon)
                        .accessibilityLabel("Clear Queue")
                        .accessibilityIdentifier("helvet.queue.clear")
                    }
                }

                if queueItems.isEmpty {
                    emptyQueueView
                } else {
                    queueSummaryHeader
                        .padding(.horizontal, 20)
                        .padding(.bottom, 8)

                    List {
                        ForEach(Array(queueItems.enumerated()), id: \.element.id) { index, item in
                            queueRow(item, index: index)
                                .listRowBackground(HelvetTheme.canvas)
                                .listRowSeparatorTint(HelvetTheme.hairline)
                                .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
                        }
                        .onMove(perform: moveItems)
                        .onDelete(perform: deleteItems)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .environment(\.editMode, $editMode)
                    .contentMargins(.bottom, 108, for: .scrollContent)
                }
            }
            .background(HelvetTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selectedPodcastTarget) { target in
                PodcastDetailView(target: target)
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
                .font(.system(.subheadline, design: .rounded, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(HelvetTheme.inkSecondary)

            if totalRemainingSecs > 0 {
                Text("·")
                    .font(.subheadline.bold())
                    .foregroundStyle(HelvetTheme.inkTertiary)

                Text("\(formatTotalDuration(seconds: totalRemainingSecs)) left")
                    .font(.system(.subheadline, design: .rounded, weight: .medium))
                    .monospacedDigit()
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

    private func queueRow(_ item: QueueEpisodeItem, index: Int) -> some View {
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
                    AsyncArtworkView(urlString: item.podcastArtworkUrl, size: 52, isCircular: true)
                }
                .buttonStyle(.plain)

                Button {
                    selectedPodcastTarget = podTarget
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.episodeTitle)
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(isCurrent ? HelvetTheme.accent : HelvetTheme.inkPrimary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)

                        Text(item.podcastTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(HelvetTheme.inkSecondary)
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            if hasProgress, let dur = item.durationSecs, dur > 0 {
                                let remaining = max(0, dur - Int(savedProg))
                                Text("\(formatTime(seconds: remaining)) left")
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.accent)
                                Text("·")
                                    .font(.caption2.bold())
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                                Text("\(formatTime(seconds: Int(savedProg))) / \(formatTime(seconds: dur))")
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                            } else if hasProgress {
                                Text("Resume at \(formatTime(seconds: Int(savedProg)))")
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.accent)
                            } else if let dur = item.durationSecs {
                                Text(formatTime(seconds: dur))
                                    .font(.caption2)
                                    .monospacedDigit()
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
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(HelvetTheme.accentOnFill)
                            .symbolEffect(.variableColor.iterative, isActive: audioManager.isPlaying)
                            .frame(width: 40, height: 40)
                            .background(HelvetTheme.accentFill, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(audioManager.isPlaying ? "Pause" : "Resume")
                } else {
                    Button {
                        QueueManager.shared.playQueuedItem(item, modelContext: modelContext)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                            .offset(x: 1)
                            .frame(width: 40, height: 40)
                            .background(HelvetTheme.surface, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play \(item.episodeTitle)")
                }
            }

            if hasProgress, let dur = item.durationSecs, dur > 0 {
                let ratio = min(1.0, max(0.0, savedProg / Double(dur)))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(HelvetTheme.surface)
                        Capsule().fill(HelvetTheme.accent).frame(width: geo.size.width * CGFloat(ratio))
                    }
                }
                .frame(height: 3)
                .padding(.leading, 64)
            }
        }
        .accessibilityIdentifier("helvet.queue.row.\(index)")
        .contextMenu {
            Button {
                selectedPodcastTarget = podTarget
            } label: {
                Label("View Podcast (\(item.podcastTitle))", systemImage: "radio.fill")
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
                Label("Remove from Queue", systemImage: "trash.fill")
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
            Spacer()
            ZStack {
                Circle()
                    .fill(HelvetTheme.surface)
                    .frame(width: 76, height: 76)
                Image(systemName: "list.bullet.rectangle.portrait.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkTertiary)
            }

            Text("Queue is Empty")
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(HelvetTheme.inkPrimary)

            Text("Add episodes from What's New, your Library, or Discover to line up your listening session.")
                .font(.subheadline)
                .foregroundStyle(HelvetTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("helvet.queue.emptyState")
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
