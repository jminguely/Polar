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
                BrandTheme.bgPrimary.ignoresSafeArea()

                VStack(spacing: 0) {
                    if queuedItems.isEmpty {
                        Spacer()
                        VStack(spacing: 12) {
                            Image(systemName: "tray")
                                .font(.system(size: 40))
                                .foregroundStyle(BrandTheme.textMuted)
                            Text("Up Next is empty")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.white)
                            Text("Swipe right on episodes in any podcast to add them to your queue.")
                                .font(.system(size: 13))
                                .foregroundStyle(BrandTheme.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                        }
                        Spacer()
                    } else {
                        List {
                            ForEach(queuedItems) { item in
                                let isCurrent = audioManager.currentEpisode?.episodeGuid == item.episodeGuid
                                let savedProg = audioManager.getSavedProgress(for: item.episodeGuid) ?? Double(item.progressSecs)
                                let hasProgress = savedProg > 10

                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 12) {
                                        AsyncArtworkView(urlString: item.podcastArtworkUrl, size: 44, cornerRadius: 8)

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.episodeTitle)
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(isCurrent ? audioManager.currentPalette.accent : Color.white)
                                                .lineLimit(1)
                                            HStack(spacing: 6) {
                                                Text(item.podcastTitle)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(BrandTheme.textSecondary)
                                                    .lineLimit(1)
                                                if hasProgress, let dur = item.durationSecs, dur > 0 {
                                                    let remaining = max(0, dur - Int(savedProg))
                                                    Text("• \(formatTime(seconds: remaining)) left")
                                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                                        .foregroundStyle(audioManager.currentPalette.accent)
                                                }
                                            }
                                        }

                                        Spacer()

                                        if isCurrent {
                                            Image(systemName: audioManager.isPlaying ? "waveform" : "pause.circle.fill")
                                                .font(.system(size: 20))
                                                .foregroundStyle(audioManager.currentPalette.accent)
                                                .symbolEffect(.variableColor.iterative, isActive: audioManager.isPlaying)
                                        } else {
                                            Button {
                                                QueueManager.shared.playQueuedItem(item, modelContext: modelContext)
                                                dismiss()
                                            } label: {
                                                Image(systemName: "play.circle.fill")
                                                    .font(.system(size: 24))
                                                    .foregroundStyle(audioManager.currentPalette.accent)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }

                                    if hasProgress, let dur = item.durationSecs, dur > 0 {
                                        let ratio = min(1.0, max(0.0, savedProg / Double(dur)))
                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Color.white.opacity(0.12))
                                                Capsule().fill(audioManager.currentPalette.accent).frame(width: geo.size.width * CGFloat(ratio))
                                            }
                                        }
                                        .frame(height: 3)
                                    }
                                }
                                .padding(.vertical, 4)
                                .listRowBackground(BrandTheme.bgSecondary)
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
                            .foregroundStyle(Color.white)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .foregroundStyle(Color.white)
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
