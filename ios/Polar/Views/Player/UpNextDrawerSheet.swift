import SwiftUI
import SwiftData

public struct UpNextDrawerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Bindable var audioManager = AudioManager.shared

    @Query(sort: \QueueEpisodeItem.position, order: .forward)
    private var queuedItems: [QueueEpisodeItem]

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                HelvetTheme.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    if queuedItems.isEmpty {
                        Spacer()
                        VStack(spacing: 14) {
                            ZStack {
                                Circle()
                                    .fill(HelvetTheme.surface)
                                    .frame(width: 72, height: 72)
                                Image(systemName: "tray.fill")
                                    .font(.system(size: 28, weight: .semibold))
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                            }
                            Text("Up Next is Empty")
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                            Text("Add episodes from What's New or any podcast to build your listening queue.")
                                .font(.subheadline)
                                .foregroundStyle(HelvetTheme.inkSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 36)
                        }
                        Spacer()
                    } else {
                        List {
                            ForEach(queuedItems) { item in
                                let isCurrent = audioManager.currentEpisode?.episodeGuid == item.episodeGuid
                                let savedProg = audioManager.getSavedProgress(for: item.episodeGuid) ?? Double(item.progressSecs)
                                let hasProgress = savedProg > 10

                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 12) {
                                        AsyncArtworkView(urlString: item.podcastArtworkUrl, size: 46, isCircular: true)

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.episodeTitle)
                                                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                                .foregroundStyle(isCurrent ? HelvetTheme.accent : HelvetTheme.inkPrimary)
                                                .lineLimit(1)
                                            HStack(spacing: 6) {
                                                Text(item.podcastTitle)
                                                    .font(.caption)
                                                    .foregroundStyle(HelvetTheme.inkSecondary)
                                                    .lineLimit(1)
                                                if hasProgress, let dur = item.durationSecs, dur > 0 {
                                                    let remaining = max(0, dur - Int(savedProg))
                                                    Text("· \(formatTime(seconds: remaining)) left")
                                                        .font(.caption2.weight(.semibold))
                                                        .monospacedDigit()
                                                        .foregroundStyle(HelvetTheme.accent)
                                                }
                                            }
                                        }

                                        Spacer()

                                        if isCurrent {
                                            Image(systemName: audioManager.isPlaying ? "waveform" : "pause.fill")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(HelvetTheme.accentOnFill)
                                                .symbolEffect(.variableColor.iterative, isActive: audioManager.isPlaying)
                                                .frame(width: 36, height: 36)
                                                .background(HelvetTheme.accentFill, in: Circle())
                                        } else {
                                            Button {
                                                QueueManager.shared.playQueuedItem(item, modelContext: modelContext)
                                                dismiss()
                                            } label: {
                                                Image(systemName: "play.fill")
                                                    .font(.system(size: 13, weight: .bold))
                                                    .foregroundStyle(HelvetTheme.inkPrimary)
                                                    .offset(x: 1)
                                                    .frame(width: 36, height: 36)
                                                    .background(HelvetTheme.surface, in: Circle())
                                            }
                                            .buttonStyle(.plain)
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
                                        .padding(.leading, 58)
                                    }
                                }
                                .padding(.vertical, 6)
                                .listRowBackground(HelvetTheme.canvas)
                                .listRowSeparatorTint(HelvetTheme.hairline)
                            }
                            .onDelete(perform: deleteQueueItems)
                            .onMove(perform: moveQueueItems)
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .navigationTitle("Up Next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !queuedItems.isEmpty {
                        EditButton()
                            .foregroundStyle(HelvetTheme.inkPrimary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.system(.callout, design: .rounded, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                }
            }
        }
    }

    private func deleteQueueItems(at offsets: IndexSet) {
        let guidsToDelete = offsets.map { queuedItems[$0].episodeGuid }
        for guid in guidsToDelete {
            QueueManager.shared.remove(episodeGuid: guid, modelContext: modelContext)
        }
    }

    private func moveQueueItems(from source: IndexSet, to destination: Int) {
        var items = queuedItems
        items.move(fromOffsets: source, toOffset: destination)
        QueueManager.shared.reorder(orderedItems: items, modelContext: modelContext)
    }
}
