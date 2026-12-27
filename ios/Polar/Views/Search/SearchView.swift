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
            VStack(spacing: 0) {
                HelvetRootHeader("Discover") {
                    Button {
                        showRSSSheet = true
                    } label: {
                        Image(systemName: "link.badge.plus")
                            .font(.callout.weight(.semibold))
                    }
                    .buttonStyle(.polarIcon)
                    .accessibilityLabel("Add RSS Feed")
                    .accessibilityIdentifier("helvet.discover.addRSS")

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

                // Warm-Stone Capsule Search Field
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HelvetTheme.inkTertiary)

                    TextField("Search podcast directory…", text: $queryText)
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(HelvetTheme.inkPrimary)
                        .submitLabel(.search)
                        .onSubmit {
                            performSearch()
                        }
                        .accessibilityIdentifier("helvet.discover.search")

                    if !queryText.isEmpty {
                        Button {
                            queryText = ""
                            results = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(HelvetTheme.inkTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(HelvetTheme.surface, in: Capsule())
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 12)

                if isSearching {
                    Spacer()
                    ProgressView("Searching PodcastIndex…")
                        .tint(HelvetTheme.inkPrimary)
                        .foregroundStyle(HelvetTheme.inkSecondary)
                    Spacer()
                } else if results.isEmpty && !queryText.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(HelvetTheme.surface)
                                .frame(width: 68, height: 68)
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(HelvetTheme.inkTertiary)
                        }
                        Text("No podcasts found for \"\(queryText)\"")
                            .font(.system(.subheadline, design: .rounded, weight: .medium))
                            .foregroundStyle(HelvetTheme.inkSecondary)
                    }
                    Spacer()
                } else if results.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.element.feed_url) { index, item in
                                searchResultRow(item)

                                if index < results.count - 1 {
                                    Rectangle()
                                        .fill(HelvetTheme.hairline)
                                        .frame(height: HelvetTheme.hairlineWidth)
                                        .padding(.leading, 84)
                                        .padding(.trailing, 20)
                                }
                            }
                        }
                        .padding(.bottom, 108)
                    }
                }
            }
            .background(HelvetTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $browseTarget) { target in
                PodcastDetailView(target: target)
            }
            .sheet(isPresented: $showRSSSheet) {
                directRSSSheet
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
        }
    }

    private func searchResultRow(_ item: APISearchResult) -> some View {
        let isAlreadySubscribed = subscribedPodcasts.contains {
            $0.feedUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == item.feed_url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let targetPod = target(for: item)

        return HStack(spacing: 12) {
            NavigationLink(destination: PodcastDetailView(target: targetPod)) {
                HStack(spacing: 12) {
                    AsyncArtworkView(urlString: item.artwork_url, size: 54, cornerRadius: 12)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title ?? "Untitled")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(HelvetTheme.inkPrimary)
                            .lineLimit(1)
                            .multilineTextAlignment(.leading)

                        if let author = item.author, !author.isEmpty {
                            Text(author)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(HelvetTheme.inkSecondary)
                                .lineLimit(1)
                                .multilineTextAlignment(.leading)
                        }

                        if let epCount = item.episode_count {
                            Text("\(epCount) episodes")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(HelvetTheme.inkTertiary)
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
                        .font(.system(.caption, design: .rounded, weight: .semibold))
                        .foregroundStyle(HelvetTheme.accentOnFill)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(HelvetTheme.accentFill, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Spacer()
            ZStack {
                Circle()
                    .fill(HelvetTheme.surface)
                    .frame(width: 76, height: 76)
                Image(systemName: "waveform")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkTertiary)
            }

            Text("Find Your Next Podcast")
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(HelvetTheme.inkPrimary)

            Text("Search across millions of shows via PodcastIndex, preview episodes without subscribing, or paste any RSS feed URL.")
                .font(.subheadline)
                .foregroundStyle(HelvetTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            Button {
                showRSSSheet = true
            } label: {
                Label("Open or Subscribe by RSS URL", systemImage: "link")
            }
            .buttonStyle(.polarSecondary)
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var directRSSSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("Enter the RSS feed URL of any podcast to browse its episodes or subscribe directly.")
                    .font(.subheadline)
                    .foregroundStyle(HelvetTheme.inkSecondary)

                TextField("https://example.com/podcast.xml", text: $directRSSUrl)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                    .padding(14)
                    .background(HelvetTheme.surface, in: RoundedRectangle(cornerRadius: HelvetTheme.radiusControl, style: .continuous))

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
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.polarSecondary)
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
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.polarPrimary)
                    .disabled(directRSSUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubscribing)
                }
            }
            .padding(20)
            .background(HelvetTheme.canvas.ignoresSafeArea())
            .navigationTitle("Add RSS Feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showRSSSheet = false }
                        .foregroundStyle(HelvetTheme.inkSecondary)
                }
            }
        }
    }

    private func performSearch() {
        let query = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        let subscribedUrls = Set(subscribedPodcasts.map(\.feedUrl))

        Task {
            do {
                let found = try await PodcastDirectoryService.shared.search(
                    query: query,
                    subscribedFeedUrls: subscribedUrls
                )
                await MainActor.run {
                    results = found
                    isSearching = false
                }
            } catch {
                await MainActor.run {
                    isSearching = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func subscribe(to item: APISearchResult) {
        let normFeed = PodcastItem.normalizeFeedUrl(item.feed_url)
        if let existing = allPodcasts.first(where: { PodcastItem.normalizeFeedUrl($0.feedUrl) == normFeed }) {
            existing.isSubscribed = true
            if existing.artworkUrl == nil { existing.artworkUrl = item.artwork_url }
            if existing.author == nil { existing.author = item.author }
            if existing.itunesId == nil, let cid = item.id { existing.itunesId = String(cid) }
        } else {
            let pod = PodcastItem(
                title: item.title ?? "Podcast",
                feedUrl: item.feed_url,
                artworkUrl: item.artwork_url,
                itunesId: item.id.map(String.init),
                author: item.author,
                podcastDescription: item.description,
                isSubscribed: true,
                syncOrder: "newest_first"
            )
            modelContext.insert(pod)
        }
        try? modelContext.save()

        Task {
            await SyncManager.shared.sync(modelContext: modelContext, force: true)
        }
    }

    private func subscribeDirectRSS() {
        let url = directRSSUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        isSubscribing = true

        Task {
            do {
                let fetchRes = try await RSSFeedService.shared.fetchFeed(urlString: url)
                await MainActor.run {
                    let normFeed = PodcastItem.normalizeFeedUrl(url)
                    let parsed: ParsedRSSFeed?
                    if case .updated(let p) = fetchRes { parsed = p } else { parsed = nil }

                    if let existing = allPodcasts.first(where: { PodcastItem.normalizeFeedUrl($0.feedUrl) == normFeed }) {
                        existing.isSubscribed = true
                        if let parsed {
                            existing.title = parsed.title
                            existing.artworkUrl = parsed.artworkUrl ?? existing.artworkUrl
                            existing.author = parsed.author ?? existing.author
                            existing.podcastDescription = parsed.description ?? existing.podcastDescription
                            existing.websiteUrl = parsed.websiteUrl ?? existing.websiteUrl
                            EpisodeCacheManager.shared.saveEpisodes(parsed.episodes, for: existing.id)
                        }
                    } else {
                        let pod = PodcastItem(
                            title: parsed?.title ?? "Podcast",
                            feedUrl: url,
                            artworkUrl: parsed?.artworkUrl,
                            websiteUrl: parsed?.websiteUrl,
                            author: parsed?.author,
                            podcastDescription: parsed?.description,
                            isSubscribed: true,
                            syncOrder: "newest_first",
                            feedETag: parsed?.etag,
                            feedLastModified: parsed?.lastModified
                        )
                        modelContext.insert(pod)
                        if let parsed {
                            EpisodeCacheManager.shared.saveEpisodes(parsed.episodes, for: pod.id)
                        }
                    }
                    try? modelContext.save()
                    isSubscribing = false
                    showRSSSheet = false
                    directRSSUrl = ""
                }
                await SyncManager.shared.sync(modelContext: modelContext, force: true)
            } catch {
                await MainActor.run {
                    isSubscribing = false
                    errorMessage = "Could not load RSS feed: \(error.localizedDescription)"
                }
            }
        }
    }
}
