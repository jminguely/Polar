import SwiftUI
import SwiftData

public struct JournalView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \JournalEntryItem.playedAt, order: .reverse)
    private var allEntries: [JournalEntryItem]

    @State private var filterMode: JournalFilter = .all
    @State private var searchText: String = ""
    @State private var showSettings: Bool = false
    @State private var showStatsDashboard: Bool = false
    @Bindable var syncManager = SyncManager.shared

    public enum JournalFilter: String, CaseIterable {
        case all = "All"
        case finished = "Finished"
        case skipped = "Skipped"
        case rated = "Rated"
        case notes = "Notes"
    }

    public init() {}

    public var filteredEntries: [JournalEntryItem] {
        var list = allEntries

        switch filterMode {
        case .all:
            break
        case .finished:
            list = list.filter { $0.completionType == "finished" && !$0.isSkipped }
        case .skipped:
            list = list.filter { $0.completionType == "skipped" || $0.isSkipped }
        case .rated:
            list = list.filter { $0.rating != nil }
        case .notes:
            list = list.filter { $0.personalNote != nil && !($0.personalNote!.isEmpty) }
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter {
                $0.episodeTitle.localizedCaseInsensitiveContains(q) ||
                $0.podcastTitle.localizedCaseInsensitiveContains(q) ||
                ($0.personalNote?.localizedCaseInsensitiveContains(q) ?? false)
            }
        }
        return list
    }

    public var totalListenedHours: Double {
        let secs = allEntries.filter { !$0.isSkipped }.reduce(0) {
            $0 + ($1.timeListenedSecs ?? $1.episodeDurationSecs ?? 0)
        }
        return Double(secs) / 3600.0
    }

    private var finishedCount: Int {
        allEntries.filter { !$0.isSkipped && $0.completionType == "finished" }.count
    }

    private var skippedCount: Int {
        allEntries.filter { $0.isSkipped || $0.completionType == "skipped" }.count
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HelvetRootHeader("Journal") {
                    Button {
                        showStatsDashboard = true
                    } label: {
                        Image(systemName: "chart.bar.fill")
                            .font(.callout.weight(.semibold))
                    }
                    .buttonStyle(.polarIcon)
                    .accessibilityLabel("Listening Insights")
                    .accessibilityIdentifier("helvet.journal.statsButton")

                    Button {
                        Task { await syncManager.sync(modelContext: modelContext) }
                    } label: {
                        if syncManager.isSyncing {
                            ProgressView().tint(HelvetTheme.inkPrimary).scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.callout.weight(.semibold))
                        }
                    }
                    .buttonStyle(.polarIcon)
                    .accessibilityLabel("Sync Journal")

                    #if !targetEnvironment(macCatalyst)
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.callout.weight(.semibold))
                    }
                    .buttonStyle(.polarIcon)
                    .accessibilityLabel("Settings")
                    #endif
                }

                if allEntries.isEmpty {
                    emptyJournalView
                } else {
                    ScrollView {
                        VStack(spacing: 18) {
                            // Compact Centered Interactive Helvet 2.0 Stat Tiles (maxWidth 112pt each)
                            HStack(spacing: 12) {
                                Button {
                                    showStatsDashboard = true
                                } label: {
                                    HelvetStatTile(
                                        icon: "headphones",
                                        value: String(format: "%.1fh", totalListenedHours),
                                        label: "Listened",
                                        accentDot: HelvetTheme.accent
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("helvet.journal.statsTile")

                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        filterMode = filterMode == .finished ? .all : .finished
                                    }
                                } label: {
                                    HelvetStatTile(
                                        icon: "checkmark.circle",
                                        value: "\(finishedCount)",
                                        label: "Finished",
                                        accentDot: filterMode == .finished ? HelvetTheme.positive : nil
                                    )
                                }
                                .buttonStyle(.plain)

                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        filterMode = filterMode == .skipped ? .all : .skipped
                                    }
                                } label: {
                                    HelvetStatTile(
                                        icon: "slash.circle",
                                        value: "\(skippedCount)",
                                        label: "Skipped",
                                        accentDot: filterMode == .skipped ? HelvetTheme.warning : nil
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 20)
                            .padding(.top, 4)

                            // Quiet Warm-Stone Search Pill
                            HStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HelvetTheme.inkTertiary)

                                TextField("Search journal & notes…", text: $searchText)
                                    .font(.system(.body, design: .rounded))
                                    .foregroundStyle(HelvetTheme.inkPrimary)
                                    .accessibilityIdentifier("helvet.journal.search")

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

                            // Quiet Typographic Filter Strip (Bold rounded text + 6pt accent dot)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 18) {
                                    ForEach(JournalFilter.allCases, id: \.self) { filter in
                                        let isSelected = filterMode == filter
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                filterMode = filter
                                            }
                                        } label: {
                                            VStack(spacing: 5) {
                                                Text(filter.rawValue)
                                                    .font(.system(.subheadline, design: .rounded, weight: isSelected ? .bold : .medium))
                                                    .foregroundStyle(isSelected ? HelvetTheme.inkPrimary : HelvetTheme.inkSecondary)
                                                MicroDot(isSelected ? HelvetTheme.accent : .clear, size: 5)
                                            }
                                            .padding(.vertical, 2)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("helvet.journal.filter.\(filter.rawValue.lowercased())")
                                    }
                                }
                                .padding(.horizontal, 20)
                            }

                            // Airy Borderless Entries List on Canvas
                            LazyVStack(spacing: 0) {
                                ForEach(Array(filteredEntries.enumerated()), id: \.element.id) { index, entry in
                                    NavigationLink(destination: JournalEntryDetailView(entry: entry)) {
                                        journalRow(for: entry)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("helvet.journal.entry.\(index)")

                                    if index < filteredEntries.count - 1 {
                                        Rectangle()
                                            .fill(HelvetTheme.hairline)
                                            .frame(height: HelvetTheme.hairlineWidth)
                                            .padding(.leading, 76)
                                            .padding(.trailing, 20)
                                    }
                                }
                            }
                            .padding(.bottom, 108)
                        }
                    }
                    .refreshable {
                        await syncManager.sync(modelContext: modelContext)
                    }
                }
            }
            .background(HelvetTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showStatsDashboard) {
                StatsDashboardView()
            }
        }
    }

    private func journalRow(for entry: JournalEntryItem) -> some View {
        let isSkip = entry.isSkipped || entry.completionType.lowercased() == "skipped"
        let listened = entry.timeListenedSecs ?? entry.episodeDurationSecs ?? 0

        return HStack(alignment: .top, spacing: 12) {
            AsyncArtworkView(urlString: entry.podcastArtworkUrl, size: 46, cornerRadius: 11)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(entry.podcastTitle)
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(HelvetTheme.inkSecondary)
                        .lineLimit(1)

                    Text("·")
                        .font(.caption.bold())
                        .foregroundStyle(HelvetTheme.inkTertiary)

                    Text(entry.playedAt.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(HelvetTheme.inkTertiary)

                    Spacer(minLength: 4)

                    if let r = entry.rating {
                        HStack(spacing: 2) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(HelvetTheme.warning)
                            Text("\(r)")
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(HelvetTheme.inkPrimary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(HelvetTheme.surface, in: Capsule())
                    }
                }

                Text(entry.episodeTitle)
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let note = entry.personalNote, !note.isEmpty {
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(HelvetTheme.inkSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(HelvetTheme.surface, in: RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous))
                        .padding(.top, 2)
                }

                HStack(spacing: 10) {
                    if listened > 0 {
                        Label(formatTime(seconds: listened), systemImage: "headphones")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(HelvetTheme.inkTertiary)
                    }

                    if !entry.sortedBookmarks.isEmpty {
                        Label("\(entry.sortedBookmarks.count)", systemImage: "bookmark.fill")
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(HelvetTheme.inkSecondary)
                    }

                    Spacer()

                    HelvetStatusPill(
                        isSkip ? "Skipped" : entry.completionType.capitalized,
                        kind: isSkip ? .warning : .positive
                    )
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    private var emptyJournalView: some View {
        VStack(spacing: 16) {
            Spacer()
            ZStack {
                Circle()
                    .fill(HelvetTheme.surface)
                    .frame(width: 76, height: 76)
                Image(systemName: "book.pages.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkTertiary)
            }

            Text("Your Journal is Waiting")
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(HelvetTheme.inkPrimary)

            Text("As you listen to episodes, Polar builds your chronology with ratings, reflections, and time listened.")
                .font(.subheadline)
                .foregroundStyle(HelvetTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("helvet.journal.emptyState")
    }
}
