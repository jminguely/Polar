import SwiftUI

public struct TranscriptSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var transcriptService = TranscriptService.shared
    @Bindable var audioManager = AudioManager.shared

    @State private var searchText: String = ""

    public init() {}

    private var filteredLines: [TranscriptLine] {
        if searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            return transcriptService.lines
        }
        return transcriptService.lines.filter {
            $0.text.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var currentLineId: String? {
        let t = audioManager.currentTime
        return transcriptService.lines.first(where: { t >= $0.startSeconds && t <= $0.endSeconds })?.id
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                BrandTheme.bgPrimary.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Search Bar (Borderless Warm-Stone Capsule)
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HelvetTheme.inkTertiary)

                        TextField("Search transcript…", text: $searchText)
                            .font(.system(.body, design: .rounded))
                            .foregroundStyle(HelvetTheme.inkPrimary)

                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(HelvetTheme.inkTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(HelvetTheme.surface, in: Capsule())
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)

                    // Transcript List
                    if transcriptService.isLoading {
                        Spacer()
                        ProgressView().tint(HelvetTheme.inkPrimary)
                        Spacer()
                    } else if filteredLines.isEmpty {
                        Spacer()
                        VStack(spacing: 12) {
                            Image(systemName: searchText.isEmpty ? "quote.bubble" : "magnifyingglass")
                                .font(.system(size: 38))
                                .foregroundStyle(BrandTheme.textMuted.opacity(0.8))

                            Text(searchText.isEmpty ? "No Transcript Available" : "No Results Found")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkPrimary)

                            Text(searchText.isEmpty ? "This episode does not provide an embedded transcript or chapter markers." : "No transcript lines matched \"\(searchText)\".")
                                .font(.system(size: 13))
                                .foregroundStyle(BrandTheme.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 36)
                        }
                        Spacer()
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 14) {
                                    ForEach(filteredLines) { line in
                                        let isCurrent = currentLineId == line.id

                                        Button {
                                            audioManager.seek(to: line.startSeconds)
                                        } label: {
                                            HStack(alignment: .top, spacing: 12) {
                                                Text(formatTimestamp(line.startSeconds))
                                                    .font(.caption.weight(.bold))
                                                    .monospacedDigit()
                                                    .foregroundStyle(isCurrent ? HelvetTheme.accent : HelvetTheme.inkTertiary)
                                                    .frame(width: 48, alignment: .leading)

                                                Text(line.text)
                                                    .font(.system(.subheadline, weight: isCurrent ? .semibold : .regular))
                                                    .foregroundStyle(isCurrent ? HelvetTheme.inkPrimary : HelvetTheme.inkSecondary)
                                                    .multilineTextAlignment(.leading)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 10)
                                            .background(isCurrent ? HelvetTheme.surface : Color.clear, in: RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                        .id(line.id)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 16)
                            }
                            .onChange(of: currentLineId) { _, newId in
                                if let target = newId, searchText.isEmpty {
                                    withAnimation(.easeInOut(duration: 0.3)) {
                                        proxy.scrollTo(target, anchor: .center)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Transcript")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .foregroundStyle(HelvetTheme.inkPrimary)
                }
            }
            .task {
                if let ep = audioManager.currentEpisode {
                    await transcriptService.loadTranscript(for: ep)
                }
            }
        }
    }

    private func formatTimestamp(_ secs: Double) -> String {
        let s = Int(secs)
        let m = s / 60
        return String(format: "%d:%02d", m, s % 60)
    }
}
