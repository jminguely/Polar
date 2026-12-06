import SwiftUI
import SwiftData

public struct SearchView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var allPodcasts: [PodcastItem]

    @State private var queryText: String = ""
    @State private var results: [APISearchResult] = []
    @State private var isSearching: Bool = false
    @State private var errorMessage: String?
    @State private var showRSSSheet: Bool = false
    @State private var showSettings: Bool = false
    @State private var directRSSUrl: String = ""
    @State private var isSubscribing: Bool = false
    @State private var browseTarget: PodcastTarget? = nil

    public init() {}

    private var subscribedPodcasts: [PodcastItem] {
        allPodcasts.filter { $0.isSubscribed }
    }

    private func target(for item: APISearchResult) -> PodcastTarget {
        let cleanTarget = item.feed_url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let local = allPodcasts.first(where: {
            $0.feedUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == cleanTarget
        }) {
            return PodcastTarget(podcast: local)
        }
        return PodcastTarget(searchResult: item)
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                BrandTheme.bgPrimary.ignoresSafeArea()

                VStack(spacing: 0) {
                    if isSearching {
                        ProgressView("Searching PodcastIndex...")
                            .tint(BrandTheme.cyan)
                            .foregroundStyle(BrandTheme.textSecondary)
                            .padding(.top, 40)
                        Spacer()
                    } else if results.isEmpty && !queryText.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 40))
                                .foregroundStyle(BrandTheme.textMuted)
                            Text("No podcasts found for \"\(queryText)\"")
                                .font(.system(size: 15))
                                .foregroundStyle(BrandTheme.textSecondary)
                        }
                        .padding(.top, 60)
                        Spacer()
                    } else if results.isEmpty {
                        emptyStateView
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 12) {
                                ForEach(results) { item in
                                    searchResultCard(item)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                            .padding(.bottom, 90)
                        }
                    }
                }
            }
            .navigationTitle("Discover")
            .searchable(text: $queryText, prompt: "Search podcast directory...")
            .onSubmit(of: .search) {
                performSearch()
            }
            .navigationDestination(item: $browseTarget) { target in
                PodcastDetailView(target: target)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(BrandTheme.textSecondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showRSSSheet = true
                    } label: {
                        Label("Add RSS", systemImage: "link.badge.plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(BrandTheme.cyan)
                    }
                }
            }
            .sheet(isPresented: $showRSSSheet) {
                directRSSSheet
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
        }
    }

    private func searchResultCard(_ item: APISearchResult) -> some View {
        let isAlreadySubscribed = subscribedPodcasts.contains {
            $0.feedUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == item.feed_url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let targetPod = target(for: item)

        return HStack(spacing: 12) {
            NavigationLink(destination: PodcastDetailView(target: targetPod)) {
                HStack(spacing: 12) {
                    AsyncArtworkView(urlString: item.artwork_url, size: 56, cornerRadius: 12)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title ?? "Untitled")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(BrandTheme.textPrimary)
                            .lineLimit(1)
                            .multilineTextAlignment(.leading)

                        if let author = item.author, !author.isEmpty {
                            Text(author)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(BrandTheme.textSecondary)
                                .lineLimit(1)
                                .multilineTextAlignment(.leading)
                        }

                        if let epCount = item.episode_count {
                            Text("\(epCount) episodes")
                                .font(.system(size: 11))
                                .foregroundStyle(BrandTheme.textMuted)
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            if isAlreadySubscribed {
                NavigationLink(destination: PodcastDetailView(target: targetPod)) {
                    HelvetStatusPill("Subscribed", kind: .positive)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    subscribe(to: item)
                } label: {
                    Text("Subscribe")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(HelvetTheme.accentOnFill)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(HelvetTheme.accentFill)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .polarCard(cornerRadius: 16)
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "waveform.and.magnifyingglass")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(BrandTheme.textMuted)

            Text("Find Your Next Favorite Podcast")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(BrandTheme.textPrimary)

            Text("Search across millions of podcasts powered by PodcastIndex, browse episodes without subscribing, or open any RSS feed directly.")
                .font(.system(size: 14))
                .foregroundStyle(BrandTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            Button {
                showRSSSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                    Text("Open or Subscribe by RSS URL")
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(HelvetTheme.inkPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(HelvetTheme.surface)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth))
            }
            .padding(.top, 8)
            Spacer()
        }
    }

    private var directRSSSheet: some View {
        NavigationStack {
            ZStack {
                BrandTheme.bgPrimary.ignoresSafeArea()

                VStack(alignment: .leading, spacing: 20) {
                    Text("Enter the RSS Feed URL of any podcast to browse its episodes or subscribe directly.")
                        .font(.system(size: 14))
                        .foregroundStyle(BrandTheme.textSecondary)

                    TextField("https://example.com/podcast.xml", text: $directRSSUrl)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .padding(14)
                        .background(BrandTheme.bgCard)
                        .foregroundStyle(BrandTheme.textPrimary)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(BrandTheme.border, lineWidth: 1)
                        )

                    Spacer()

                    VStack(spacing: 10) {
                        Button {
                            let url = directRSSUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !url.isEmpty else { return }
                            showRSSSheet = false
                            directRSSUrl = ""
                            browseTarget = PodcastTarget(feedUrl: url, title: "Podcast")
                        } label: {
                            Text("Browse Without Subscribing")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(HelvetTheme.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(HelvetTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous)
                                        .stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
                                )
                        }
                        .disabled(directRSSUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubscribing)

                        Button {
                            subscribeDirectRSS()
                        } label: {
                            HStack {
                                if isSubscribing {
                                    ProgressView().tint(HelvetTheme.accentOnFill)
                                } else {
                                    Text("Subscribe")
                                }
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(HelvetTheme.accentOnFill)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(HelvetTheme.accentFill)
                            .clipShape(RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous))
                        }
                        .disabled(directRSSUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubscribing)
                    }
                }
                .padding(20)
            }
            .navigationTitle("Add RSS Feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showRSSSheet = false }
                        .foregroundStyle(BrandTheme.textSecondary)
                }
            }
        }
    }

    private func performSearch() {
        guard !queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isSearching = true
        errorMessage = nil

        Task {
            do {
                results = try await APIClient.shared.searchDirectory(query: queryText)
                isSearching = false
            } catch {
                isSearching = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func subscribe(to item: APISearchResult) {
        Task {
            do {
                _ = try await APIClient.shared.subscribePodcast(
                    feedUrl: item.feed_url,
                    title: item.title,
                    artworkUrl: item.artwork_url
                )
                await SyncManager.shared.sync(modelContext: modelContext, force: true)
            } catch {
                print("Failed to subscribe: \(error)")
            }
        }
    }

    private func subscribeDirectRSS() {
        let url = directRSSUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        isSubscribing = true

        Task {
            do {
                _ = try await APIClient.shared.subscribePodcast(feedUrl: url)
                await SyncManager.shared.sync(modelContext: modelContext, force: true)
                isSubscribing = false
                showRSSSheet = false
                directRSSUrl = ""
            } catch {
                isSubscribing = false
                print("Failed direct subscribe: \(error)")
            }
        }
    }
}
