import SwiftUI
import Charts

public struct StatsDashboardView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var overview: APIStatsOverview?
    @State private var topPodcasts: [APITopPodcast] = []
    @State private var completionRates: [APICompletionRate] = []
    @State private var selectedPeriod: StatsPeriod = .all
    @State private var isLoading: Bool = true
    @State private var errorMessage: String?

    public enum StatsPeriod: String, CaseIterable, Hashable {
        case all = "all"
        case year = "year"
        case month = "month"

        var label: String {
            switch self {
            case .all: return "All Time"
            case .year: return "Year"
            case .month: return "Month"
            }
        }
    }

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                HelvetTheme.canvas.ignoresSafeArea()

                if isLoading {
                    ProgressView("Analyzing listening journal…")
                        .tint(HelvetTheme.inkPrimary)
                        .foregroundStyle(HelvetTheme.inkSecondary)
                } else if let error = errorMessage {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(HelvetTheme.warning)
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(HelvetTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Button("Retry") { Task { await loadStats() } }
                            .buttonStyle(.polarSecondary)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 24) {
                            // 1. Compact Centered Helvet 2.0 Stat Tiles
                            if let ov = overview {
                                kpiRow(ov)
                            }

                            // 2. Top Podcasts Bar Chart + Custom Pill Switcher
                            topPodcastsSection

                            // 3. Listening Completion Rates
                            completionRatesSection
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                        .padding(.bottom, 44)
                    }
                    .refreshable {
                        await loadStats()
                    }
                }
            }
            .navigationTitle("Listening Insights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.system(.callout, design: .rounded, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                    .accessibilityIdentifier("helvet.stats.done")
                }
            }
            .task {
                await loadStats()
            }
        }
    }

    // MARK: - Compact Centered KPI Stat Tiles (maxWidth 112pt)

    private func kpiRow(_ ov: APIStatsOverview) -> some View {
        let total = ov.total_episodes_listened + ov.total_episodes_skipped + ov.total_episodes_abandoned
        let completionPct = total > 0 ? Int((Double(ov.total_episodes_listened) / Double(total)) * 100) : 100

        return HStack(spacing: 10) {
            HelvetStatTile(
                icon: "headphones",
                value: String(format: "%.1fh", ov.total_hours_listened),
                label: "Listened",
                accentDot: HelvetTheme.accent
            )
            HelvetStatTile(
                icon: "checkmark.circle",
                value: "\(ov.total_episodes_listened)",
                label: "Completed"
            )
            HelvetStatTile(
                icon: "chart.pie",
                value: "\(completionPct)%",
                label: "\(ov.total_episodes_skipped) skipped"
            )
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Top Podcasts Section

    private var topPodcastsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Top Podcasts")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(HelvetTheme.inkPrimary)

                HelvetPillSwitcher(
                    selection: $selectedPeriod,
                    items: StatsPeriod.allCases.map {
                        .init(value: $0, label: $0.label, accessibilityID: "helvet.stats.period.\($0.rawValue)")
                    },
                    onSurfaceBackground: true
                )
                .onChange(of: selectedPeriod) { _, newPeriod in
                    Task { await loadTopPodcasts(period: newPeriod.rawValue) }
                }
            }

            if topPodcasts.isEmpty {
                Text("No listening activity recorded for this period.")
                    .font(.subheadline)
                    .foregroundStyle(HelvetTheme.inkTertiary)
                    .padding(.vertical, 16)
            } else {
                let maxHours = max(0.1, topPodcasts.prefix(6).map(\.hours_listened).max() ?? 1.0)
                VStack(spacing: 14) {
                    ForEach(Array(topPodcasts.prefix(6).enumerated()), id: \.element.id) { index, item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.title)
                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                    .foregroundStyle(HelvetTheme.inkPrimary)
                                    .lineLimit(1)

                                Spacer(minLength: 8)

                                Text(String(format: "%.1fh", item.hours_listened))
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.inkSecondary)
                            }

                            GeometryReader { geo in
                                let fraction = min(1.0, max(0.04, item.hours_listened / maxHours))
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(HelvetTheme.surfaceSubtle)
                                    Capsule()
                                        .fill(index == 0 ? HelvetTheme.accent : HelvetTheme.inkPrimary)
                                        .frame(width: max(8, geo.size.width * CGFloat(fraction)))
                                }
                            }
                            .frame(height: 7)
                        }
                    }
                }
            }
        }
        .padding(18)
        .polarCard(cornerRadius: HelvetTheme.radiusCard)
    }

    // MARK: - Completion Rates Section

    private var completionRatesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Subscription Completion")
                .font(.system(.headline, design: .rounded, weight: .bold))
                .foregroundStyle(HelvetTheme.inkPrimary)

            if completionRates.isEmpty {
                Text("No active subscriptions.")
                    .font(.subheadline)
                    .foregroundStyle(HelvetTheme.inkTertiary)
            } else {
                VStack(spacing: 14) {
                    ForEach(completionRates.prefix(8)) { sub in
                        VStack(spacing: 6) {
                            HStack {
                                Text(sub.title)
                                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                                    .foregroundStyle(HelvetTheme.inkPrimary)
                                    .lineLimit(1)

                                Spacer()

                                Text("\(sub.listened_episodes)/\(sub.total_feed_episodes) · \(Int(sub.completion_rate_pct))%")
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                    .foregroundStyle(HelvetTheme.inkSecondary)
                            }

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(HelvetTheme.surfaceSubtle)
                                        .frame(height: 6)

                                    Capsule()
                                        .fill(sub.completion_rate_pct >= 80 ? HelvetTheme.positive : HelvetTheme.accent)
                                        .frame(width: max(6, geo.size.width * CGFloat(sub.completion_rate_pct / 100.0)), height: 6)
                                }
                            }
                            .frame(height: 6)
                        }
                    }
                }
            }
        }
        .padding(18)
        .polarCard(cornerRadius: HelvetTheme.radiusCard)
    }

    // MARK: - Networking

    private func loadStats() async {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            overview = HelvetQAFixtures.sampleStatsOverview
            topPodcasts = HelvetQAFixtures.sampleTopPodcasts
            completionRates = HelvetQAFixtures.sampleCompletionRates
            isLoading = false
            return
        }
        #endif

        isLoading = true
        defer { isLoading = false }
        do {
            async let fetchOv = APIClient.shared.fetchStatsOverview()
            async let fetchTop = APIClient.shared.fetchTopPodcasts(period: selectedPeriod.rawValue, limit: 10)
            async let fetchComp = APIClient.shared.fetchCompletionRates()

            let (ov, top, comp) = try await (fetchOv, fetchTop, fetchComp)
            overview = ov
            topPodcasts = top
            completionRates = comp
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadTopPodcasts(period: String) async {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return
        }
        #endif
        do {
            topPodcasts = try await APIClient.shared.fetchTopPodcasts(period: period, limit: 10)
        } catch {
            print("Failed to fetch top podcasts: \(error)")
        }
    }
}
