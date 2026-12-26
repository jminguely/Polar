import SwiftUI
import SwiftData

public struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<PodcastItem> { $0.isSubscribed }, sort: \.title)
    private var podcasts: [PodcastItem]

    @Query(sort: \PlaylistItem.updatedAt, order: .reverse)
    private var playlists: [PlaylistItem]

    @Query(sort: \PlaylistEpisodeItem.position, order: .forward)
    private var allPlaylistEpisodes: [PlaylistEpisodeItem]

    @State private var selectedSection: LibrarySection
    @State private var searchText: String = ""
    @State private var showSettings: Bool = false
    @State private var showNewPlaylistAlert: Bool = false
    @State private var newPlaylistTitle: String = ""

    @Bindable var syncManager = SyncManager.shared
    @Bindable var playlistManager = PlaylistManager.shared

    public enum LibrarySection: Int, CaseIterable, Hashable {
        case subscriptions = 0
        case playlists = 1
    }

    private var gridColumns: [GridItem] {
        #if targetEnvironment(macCatalyst)
        [GridItem(.adaptive(minimum: 156, maximum: 200), spacing: 18, alignment: .top)]
        #else
        if UIDevice.current.userInterfaceIdiom == .pad {
            return [GridItem(.adaptive(minimum: 164, maximum: 210), spacing: 18, alignment: .top)]
        }
        return [
            GridItem(.flexible(), spacing: 16, alignment: .top),
            GridItem(.flexible(), spacing: 16, alignment: .top)
        ]
        #endif
    }

    public init(initialSection: LibrarySection = .subscriptions) {
        self._selectedSection = State(initialValue: initialSection)
    }

    public var filteredPodcasts: [PodcastItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            return podcasts
        }
        return podcasts.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HelvetRootHeader(selectedSection == .subscriptions ? "Library" : "Playlists") {
                    if selectedSection == .playlists {
                        Button {
                            newPlaylistTitle = ""
                            showNewPlaylistAlert = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.callout.weight(.bold))
                        }
                        .buttonStyle(.polarIcon)
                        .accessibilityLabel("New Playlist")
                        .accessibilityIdentifier("helvet.library.newPlaylist")
                    }

                    Button {
                        Task {
                            await syncManager.sync(modelContext: modelContext)
                            await playlistManager.syncPlaylists(modelContext: modelContext)
                        }
                    } label: {
                        if syncManager.isSyncing {
                            ProgressView().tint(HelvetTheme.inkPrimary).scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.callout.weight(.semibold))
                        }
                    }
                    .buttonStyle(.polarIcon)
                    .accessibilityLabel("Sync Library")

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

                // Custom Helvet 2.0 Pill Switcher (Replaces System UISegmentedControl)
                HStack {
                    #if targetEnvironment(macCatalyst)
                    HelvetPillSwitcher(
                        selection: $selectedSection,
                        items: [
                            .init(
                                value: .subscriptions,
                                label: "Subscriptions · \(podcasts.count)",
                                accessibilityID: "helvet.library.switcher.subscriptions"
                            ),
                            .init(
                                value: .playlists,
                                label: "Playlists · \(playlists.count)",
                                accessibilityID: "helvet.library.switcher.playlists"
                            )
                        ]
                    )
                    .frame(maxWidth: 380)
                    Spacer(minLength: 0)
                    #else
                    HelvetPillSwitcher(
                        selection: $selectedSection,
                        items: [
                            .init(
                                value: .subscriptions,
                                label: "Subscriptions · \(podcasts.count)",
                                accessibilityID: "helvet.library.switcher.subscriptions"
                            ),
                            .init(
                                value: .playlists,
                                label: "Playlists · \(playlists.count)",
                                accessibilityID: "helvet.library.switcher.playlists"
                            )
                        ]
                    )
                    #endif
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 12)

                if selectedSection == .subscriptions {
                    subscriptionsContent
                } else {
                    PlaylistsContentView(
                        playlists: playlists,
                        allEpisodes: allPlaylistEpisodes,
                        showNewPlaylistAlert: $showNewPlaylistAlert,
                        newPlaylistTitle: $newPlaylistTitle
                    )
                }
            }
            .background(HelvetTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .alert("New Playlist", isPresented: $showNewPlaylistAlert) {
                TextField("Playlist title", text: $newPlaylistTitle)
                Button("Create") {
                    createPlaylist()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var subscriptionsContent: some View {
        VStack(spacing: 0) {
            if !podcasts.isEmpty {
                // Quiet Warm-Stone Search Pill
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HelvetTheme.inkTertiary)

                    TextField("Filter subscriptions…", text: $searchText)
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(HelvetTheme.inkPrimary)
                        .accessibilityIdentifier("helvet.library.search")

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
                .padding(.bottom, 12)
            }

            if podcasts.isEmpty {
                emptyLibraryView
            } else {
                ScrollView {
                    LazyVGrid(columns: gridColumns, spacing: 20) {
                        ForEach(Array(filteredPodcasts.enumerated()), id: \.element.id) { index, pod in
                            NavigationLink(destination: PodcastDetailView(podcast: pod)) {
                                podcastCard(for: pod)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("helvet.library.podcast.\(index)")
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    .padding(.bottom, 108)
                }
                .refreshable {
                    await syncManager.sync(modelContext: modelContext)
                }
            }
        }
    }

    private func createPlaylist() {
        let title = newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let playlist = PlaylistItem(title: title)
        modelContext.insert(playlist)
        try? modelContext.save()

        Task {
            _ = try? await APIClient.shared.createPlaylist(
                title: title,
                uuid: playlist.id
            )
        }
    }

    private var emptyLibraryView: some View {
        VStack(spacing: 16) {
            Spacer()
            ZStack {
                Circle()
                    .fill(HelvetTheme.surface)
                    .frame(width: 76, height: 76)
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkTertiary)
            }

            Text("No Subscriptions")
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(HelvetTheme.inkPrimary)

            Text("Search or discover podcasts to build your library.")
                .font(.subheadline)
                .foregroundStyle(HelvetTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("helvet.library.emptyState")
    }

    private func podcastCard(for pod: PodcastItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            AsyncArtworkView(urlString: pod.artworkUrl, size: nil, cornerRadius: HelvetTheme.radiusCard)
                .aspectRatio(1, contentMode: .fit)

            VStack(alignment: .leading, spacing: 2) {
                Text(pod.title)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(HelvetTheme.inkPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 4) {
                    Text(pod.syncOrder == "oldest_first" ? "Oldest first" : "Newest first")
                        .font(.caption)
                        .foregroundStyle(HelvetTheme.inkTertiary)
                    if pod.listenedCount > 0 {
                        Text("·")
                            .font(.caption.bold())
                            .foregroundStyle(HelvetTheme.inkTertiary)
                        Text("\(pod.listenedCount)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(HelvetTheme.inkTertiary)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }
}
