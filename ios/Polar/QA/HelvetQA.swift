import Foundation
import SwiftData
import SwiftUI
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Helvet Visual QA launch-argument protocol for Polar.
/// Compiled strictly under `#if DEBUG` so test fixtures and capture hooks never ship to Release/TestFlight.
public struct HelvetQALaunchConfig: Sendable, Equatable {
    public enum SeedMode: Sendable, Equatable {
        case none
        case rich
        case empty
    }

    public let seedMode: SeedMode
    public let forcedColorScheme: ColorScheme?
    public let macCaptureDirectory: String?

    public var isActive: Bool {
        seedMode != .none || macCaptureDirectory != nil
    }

    public static let disabled = HelvetQALaunchConfig(
        seedMode: .none,
        forcedColorScheme: nil,
        macCaptureDirectory: nil
    )

    public static var current: HelvetQALaunchConfig {
        #if DEBUG
        return parse(arguments: ProcessInfo.processInfo.arguments)
        #else
        return .disabled
        #endif
    }

    public static func parse(arguments: [String]) -> HelvetQALaunchConfig {
        var seedMode: SeedMode = .none
        if arguments.contains("--helvet-qa-empty") {
            seedMode = .empty
        } else if arguments.contains("--helvet-qa-seed") {
            seedMode = .rich
        }

        var forcedScheme: ColorScheme?
        if let idx = arguments.firstIndex(of: "--helvet-qa-appearance"), idx + 1 < arguments.count {
            switch arguments[idx + 1].lowercased() {
            case "light": forcedScheme = .light
            case "dark": forcedScheme = .dark
            default: break
            }
        }

        var captureDir: String?
        if let idx = arguments.firstIndex(of: "--helvet-qa-capture"), idx + 1 < arguments.count {
            captureDir = arguments[idx + 1]
            if seedMode == .none {
                seedMode = .rich
            }
        }

        return HelvetQALaunchConfig(
            seedMode: seedMode,
            forcedColorScheme: forcedScheme,
            macCaptureDirectory: captureDir
        )
    }
}

#if DEBUG
/// Deterministic stress-test dataset for Polar Visual QA and `make sim-seed`.
/// Uses an isolated in-memory SwiftData container and scratch artwork folder so real user data,
/// UserDefaults, and backend servers are never touched.
@MainActor
public enum HelvetQAFixtures {
    public static let anchorDate = Date(timeIntervalSince1970: 1_798_300_800)

    public static var sampleStatsOverview: APIStatsOverview {
        APIStatsOverview(
            total_episodes_listened: 142,
            total_episodes_skipped: 19,
            total_episodes_abandoned: 4,
            total_hours_listened: 96.4,
            total_podcasts_tracked: 8,
            first_listen_date: "2025-01-12T08:30:00Z"
        )
    }

    public static var sampleTopPodcasts: [APITopPodcast] {
        [
            APITopPodcast(podcast_id: 101, title: "Design Matters & Craft", artwork_url: nil, listened_count: 42, hours_listened: 34.5),
            APITopPodcast(podcast_id: 102, title: "Les Chroniques Tech", artwork_url: nil, listened_count: 36, hours_listened: 26.2),
            APITopPodcast(podcast_id: 103, title: "Science Weekly Deep", artwork_url: nil, listened_count: 29, hours_listened: 19.8),
            APITopPodcast(podcast_id: 104, title: "Minimal Mono Cast", artwork_url: nil, listened_count: 18, hours_listened: 11.4),
        ]
    }

    public static var sampleCompletionRates: [APICompletionRate] {
        [
            APICompletionRate(podcast_id: 101, title: "Design Matters & Craft", artwork_url: nil, total_feed_episodes: 48, listened_episodes: 42, completion_rate_pct: 87.5),
            APICompletionRate(podcast_id: 102, title: "Les Chroniques Tech", artwork_url: nil, total_feed_episodes: 60, listened_episodes: 36, completion_rate_pct: 60.0),
            APICompletionRate(podcast_id: 103, title: "Science Weekly Deep Dives", artwork_url: nil, total_feed_episodes: 35, listened_episodes: 29, completion_rate_pct: 82.9),
            APICompletionRate(podcast_id: 104, title: "Minimal Mono Cast", artwork_url: nil, total_feed_episodes: 40, listened_episodes: 18, completion_rate_pct: 45.0),
        ]
    }

    public static func makeContainer(seedMode: HelvetQALaunchConfig.SeedMode) -> ModelContainer {
        let schema = Schema([
            PodcastItem.self,
            NewEpisodeItem.self,
            QueueEpisodeItem.self,
            JournalEntryItem.self,
            ChapterBookmarkItem.self,
            PlaylistItem.self,
            PlaylistEpisodeItem.self,
            EpisodeProgressItem.self,
            DismissedEpisodeItem.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try! ModelContainer(for: schema, configurations: [config])

        let context = container.mainContext
        EpisodeCacheManager.shared.clearMemoryCache()
        AudioManager.shared.currentEpisode = nil
        AudioManager.shared.isPlaying = false
        AudioManager.shared.currentTime = 0
        AudioManager.shared.duration = 0
        AudioManager.shared.currentPalette = .default
        PolarAccentStore.shared.setPodcastAccent(nil)

        guard seedMode == .rich else {
            return container
        }

        populateRichFixtures(in: context)
        return container
    }

    public static func populateRichFixtures(in context: ModelContext) {
        let scratchDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("polar-qa-art-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratchDir, withIntermediateDirectories: true)

        let artDesign = generateCoverArtwork(
            filename: "pod-design.png",
            in: scratchDir,
            bgTop: (0.06, 0.28, 0.36),
            bgBottom: (0.04, 0.14, 0.20),
            accent: (0.13, 0.83, 0.93),
            ring: (0.96, 0.96, 0.95)
        )
        let artTech = generateCoverArtwork(
            filename: "pod-tech.png",
            in: scratchDir,
            bgTop: (0.28, 0.14, 0.10),
            bgBottom: (0.14, 0.07, 0.06),
            accent: (0.92, 0.42, 0.22),
            ring: (0.97, 0.94, 0.90)
        )
        let artScience = generateCoverArtwork(
            filename: "pod-science.png",
            in: scratchDir,
            bgTop: (0.08, 0.24, 0.17),
            bgBottom: (0.05, 0.13, 0.10),
            accent: (0.20, 0.78, 0.48),
            ring: (0.94, 0.97, 0.95)
        )
        let artMono = generateCoverArtwork(
            filename: "pod-mono.png",
            in: scratchDir,
            bgTop: (0.18, 0.18, 0.19),
            bgBottom: (0.09, 0.09, 0.10),
            accent: (0.85, 0.85, 0.85),
            ring: (0.95, 0.95, 0.95)
        )

        // 1. Subscribed Podcasts (stress-test long titles, multilingual EN/FR/DE, asc/desc orders)
        let pod1 = PodcastItem(
            id: 101,
            title: "Design Matters & Swiss Typography Conversations",
            feedUrl: "https://example.ch/feeds/design-matters.xml",
            artworkUrl: artDesign,
            isSubscribed: true,
            syncOrder: "oldest_first",
            syncLimit: 10,
            listenedCount: 42
        )
        let pod2 = PodcastItem(
            id: 102,
            title: "Les Chroniques de la Tech Romande",
            feedUrl: "https://example.ch/feeds/tech-romande.xml",
            artworkUrl: artTech,
            isSubscribed: true,
            syncOrder: "newest_first",
            syncLimit: 5,
            listenedCount: 36
        )
        let pod3 = PodcastItem(
            id: 103,
            title: "Science Weekly Deep Dives",
            feedUrl: "https://example.ch/feeds/science-weekly.xml",
            artworkUrl: artScience,
            isSubscribed: true,
            syncOrder: "newest_first",
            syncLimit: 8,
            listenedCount: 29
        )
        let pod4 = PodcastItem(
            id: 104,
            title: "Minimal Mono Cast · Architektur & Ton",
            feedUrl: "https://example.ch/feeds/minimal-mono.xml",
            artworkUrl: artMono,
            isSubscribed: true,
            syncOrder: "oldest_first",
            syncLimit: 5,
            listenedCount: 18
        )
        [pod1, pod2, pod3, pod4].forEach { context.insert($0) }

        // 2. Cached Episodes for Podcast Detail & My Flow
        let pod1Eps: [APIEpisode] = [
            APIEpisode(
                guid: "https://example.ch/ep/101-3",
                title: "Ep. 44: Borderless Warm Stone Surfaces & Tactile Rounded Display Type",
                description: "A deep conversation on Swiss editorial precision, contrast math, and removing chrome until only clarity remains.",
                pub_date: SyncManager.formatISO8601(anchorDate.addingTimeInterval(-3600 * 3)),
                link: "https://example.ch/ep/101-3",
                enclosure_url: "https://example.ch/audio/ep101-3.mp3",
                duration_secs: 2890,
                played: false,
                skipped: false,
                progress_secs: 865,
                progress_updated_at: SyncManager.formatISO8601(anchorDate.addingTimeInterval(-1200))
            ),
            APIEpisode(
                guid: "https://example.ch/ep/101-2",
                title: "Ep. 43: Designing Adaptive Audio Interfaces for Light & Obsidian Dark Mode",
                description: "How dynamic artwork accents harmonize with monochrome workspaces without breaking WCAG AA contrast.",
                pub_date: SyncManager.formatISO8601(anchorDate.addingTimeInterval(-86400 * 4)),
                link: "https://example.ch/ep/101-2",
                enclosure_url: "https://example.ch/audio/ep101-2.mp3",
                duration_secs: 3420,
                played: false,
                skipped: false
            ),
            APIEpisode(
                guid: "https://example.ch/ep/101-1",
                title: "Ep. 42: Grid Systems, Tabular Figures & Quiet Hierarchy",
                description: "Revisiting Josef Müller-Brockmann in native SwiftUI interfaces.",
                pub_date: SyncManager.formatISO8601(anchorDate.addingTimeInterval(-86400 * 11)),
                link: "https://example.ch/ep/101-1",
                enclosure_url: "https://example.ch/audio/ep101-1.mp3",
                duration_secs: 2610,
                played: true,
                skipped: false,
                completion_type: "finished",
                played_at: SyncManager.formatISO8601(anchorDate.addingTimeInterval(-86400 * 9)),
                rating: 5
            )
        ]
        EpisodeCacheManager.shared.saveEpisodes(pod1Eps, for: pod1.id)

        let pod2Eps: [APIEpisode] = [
            APIEpisode(
                guid: "https://example.ch/ep/102-2",
                title: "Auto-hébergement sur NAS Synology : Retour d'expérience complet après 2 ans",
                description: "Docker, sauvegardes SQLite, reverse-proxy et synchronisation locale sans cloud tiers.",
                pub_date: SyncManager.formatISO8601(anchorDate.addingTimeInterval(-3600 * 6)),
                link: "https://example.ch/ep/102-2",
                enclosure_url: "https://example.ch/audio/ep102-2.mp3",
                duration_secs: 3180,
                played: false,
                skipped: false
            ),
            APIEpisode(
                guid: "https://example.ch/ep/102-1",
                title: "RSS, Podcasts indépendants et souveraineté numérique en 2026",
                description: "Pourquoi les flux ouverts résistent mieux que les plateformes fermées.",
                pub_date: SyncManager.formatISO8601(anchorDate.addingTimeInterval(-86400 * 5)),
                link: "https://example.ch/ep/102-1",
                enclosure_url: "https://example.ch/audio/ep102-1.mp3",
                duration_secs: 2450,
                played: false,
                skipped: true,
                completion_type: "skipped"
            )
        ]
        EpisodeCacheManager.shared.saveEpisodes(pod2Eps, for: pod2.id)

        let pod3Eps: [APIEpisode] = [
            APIEpisode(
                guid: "https://example.ch/ep/103-1",
                title: "Quantum Clocks, Alpine Glaciers & Sub-Nanosecond Precision Measurement",
                description: "Inside optical lattice clocks that lose less than one second over the age of the universe.",
                pub_date: SyncManager.formatISO8601(anchorDate.addingTimeInterval(-3600 * 14)),
                link: "https://example.ch/ep/103-1",
                enclosure_url: "https://example.ch/audio/ep103-1.mp3",
                duration_secs: 2210,
                played: false,
                skipped: false
            )
        ]
        EpisodeCacheManager.shared.saveEpisodes(pod3Eps, for: pod3.id)

        let pod4Eps: [APIEpisode] = [
            APIEpisode(
                guid: "https://example.ch/ep/104-1",
                title: "Klangräume & Akustik im modernen Holzbau",
                description: "Wie Materialien und Raumgeometrie das Zuhören prägen.",
                pub_date: SyncManager.formatISO8601(anchorDate.addingTimeInterval(-86400 * 2)),
                link: "https://example.ch/ep/104-1",
                enclosure_url: "https://example.ch/audio/ep104-1.mp3",
                duration_secs: 1940,
                played: false,
                skipped: false
            )
        ]
        EpisodeCacheManager.shared.saveEpisodes(pod4Eps, for: pod4.id)

        // 3. New Releases (Inbox)
        let inb1 = NewEpisodeItem(
            id: 501,
            podcastId: pod2.id,
            podcastTitle: pod2.title,
            podcastArtworkUrl: artTech,
            episodeGuid: "https://example.ch/ep/102-2",
            title: "Auto-hébergement sur NAS Synology : Retour d'expérience complet après 2 ans",
            episodeDescription: "Docker, sauvegardes SQLite, reverse-proxy et synchronisation locale sans cloud tiers.",
            enclosureUrl: "https://example.ch/audio/ep102-2.mp3",
            durationSecs: 3180,
            pubDate: anchorDate.addingTimeInterval(-3600 * 6)
        )
        let inb2 = NewEpisodeItem(
            id: 502,
            podcastId: pod3.id,
            podcastTitle: pod3.title,
            podcastArtworkUrl: artScience,
            episodeGuid: "https://example.ch/ep/103-1",
            title: "Quantum Clocks, Alpine Glaciers & Sub-Nanosecond Precision Measurement",
            episodeDescription: "Inside optical lattice clocks that lose less than one second over the age of the universe.",
            enclosureUrl: "https://example.ch/audio/ep103-1.mp3",
            durationSecs: 2210,
            pubDate: anchorDate.addingTimeInterval(-3600 * 14)
        )
        let inb3 = NewEpisodeItem(
            id: 503,
            podcastId: pod4.id,
            podcastTitle: pod4.title,
            podcastArtworkUrl: artMono,
            episodeGuid: "https://example.ch/ep/104-1",
            title: "Klangräume & Akustik im modernen Holzbau",
            episodeDescription: "Wie Materialien und Raumgeometrie das Zuhören prägen.",
            enclosureUrl: "https://example.ch/audio/ep104-1.mp3",
            durationSecs: 1940,
            pubDate: anchorDate.addingTimeInterval(-86400 * 2)
        )
        [inb1, inb2, inb3].forEach { context.insert($0) }

        // 4. Queue Items
        let q1 = QueueEpisodeItem(
            id: 601,
            podcastId: pod1.id,
            podcastTitle: pod1.title,
            podcastArtworkUrl: artDesign,
            episodeGuid: "https://example.ch/ep/101-3",
            episodeTitle: "Ep. 44: Borderless Warm Stone Surfaces & Tactile Rounded Display Type",
            enclosureUrl: "https://example.ch/audio/ep101-3.mp3",
            durationSecs: 2890,
            position: 0,
            progressSecs: 865
        )
        let q2 = QueueEpisodeItem(
            id: 602,
            podcastId: pod2.id,
            podcastTitle: pod2.title,
            podcastArtworkUrl: artTech,
            episodeGuid: "https://example.ch/ep/102-2",
            episodeTitle: "Auto-hébergement sur NAS Synology : Retour d'expérience complet après 2 ans",
            enclosureUrl: "https://example.ch/audio/ep102-2.mp3",
            durationSecs: 3180,
            position: 1,
            progressSecs: 420
        )
        let q3 = QueueEpisodeItem(
            id: 603,
            podcastId: pod3.id,
            podcastTitle: pod3.title,
            podcastArtworkUrl: artScience,
            episodeGuid: "https://example.ch/ep/103-1",
            episodeTitle: "Quantum Clocks, Alpine Glaciers & Sub-Nanosecond Precision Measurement",
            enclosureUrl: "https://example.ch/audio/ep103-1.mp3",
            durationSecs: 2210,
            position: 2,
            progressSecs: 0
        )
        [q1, q2, q3].forEach { context.insert($0) }

        // 5. Listening Journal Entries + Bookmark
        let j1 = JournalEntryItem(
            id: 701,
            podcastId: pod1.id,
            podcastTitle: pod1.title,
            podcastArtworkUrl: artDesign,
            episodeGuid: "https://example.ch/ep/101-1",
            episodeTitle: "Ep. 42: Grid Systems, Tabular Figures & Quiet Hierarchy",
            completionType: "finished",
            episodeDurationSecs: 2610,
            timeListenedSecs: 2595,
            rating: 5,
            personalNote: "Remarkable breakdown of why generous negative space outperforms hairline borders in daily utility apps.",
            playedAt: anchorDate.addingTimeInterval(-86400 * 2),
            isSkipped: false,
            isSynced: true
        )
        let bm1 = ChapterBookmarkItem(
            id: 801,
            journalEntryId: 701,
            timestampSecs: 740,
            label: "Why tabular numerals prevent vertical jitter"
        )
        j1.appendBookmark(bm1)

        let j2 = JournalEntryItem(
            id: 702,
            podcastId: pod2.id,
            podcastTitle: pod2.title,
            podcastArtworkUrl: artTech,
            episodeGuid: "https://example.ch/ep/102-1",
            episodeTitle: "RSS, Podcasts indépendants et souveraineté numérique en 2026",
            completionType: "skipped",
            episodeDurationSecs: 2450,
            timeListenedSecs: 0,
            playedAt: anchorDate.addingTimeInterval(-86400 * 3),
            isSkipped: true,
            isSynced: true
        )

        let j3 = JournalEntryItem(
            id: 703,
            podcastId: pod3.id,
            podcastTitle: pod3.title,
            podcastArtworkUrl: artScience,
            episodeGuid: "https://example.ch/ep/103-0",
            episodeTitle: "Why Alpine Ice Cores Hold 800,000 Years of Atmospheric Memory",
            completionType: "finished",
            episodeDurationSecs: 2940,
            timeListenedSecs: 2940,
            rating: 4,
            playedAt: anchorDate.addingTimeInterval(-86400 * 5),
            isSkipped: false,
            isSynced: true
        )
        [j1, j2, j3].forEach { context.insert($0) }
        context.insert(bm1)

        // 6. Playlists
        let pl1 = PlaylistItem(
            id: "qa-playlist-commute",
            title: "Morning Commute",
            playlistDescription: "Short, focused episodes for the train ride.",
            isSmart: false,
            autoRemoveFinished: true,
            updatedAt: anchorDate,
            episodeGuids: ["https://example.ch/ep/101-3", "https://example.ch/ep/103-1"],
            lastPlayedEpisodeGuid: "https://example.ch/ep/101-3",
            lastPlayedPositionSecs: 865
        )
        let plEp1 = PlaylistEpisodeItem(
            playlistId: pl1.id,
            episodeGuid: "https://example.ch/ep/101-3",
            episodeTitle: "Ep. 44: Borderless Warm Stone Surfaces & Tactile Rounded Display Type",
            podcastId: pod1.id,
            podcastTitle: pod1.title,
            podcastArtworkUrl: artDesign,
            enclosureUrl: "https://example.ch/audio/ep101-3.mp3",
            durationSecs: 2890,
            position: 0
        )
        let plEp2 = PlaylistEpisodeItem(
            playlistId: pl1.id,
            episodeGuid: "https://example.ch/ep/103-1",
            episodeTitle: "Quantum Clocks, Alpine Glaciers & Sub-Nanosecond Precision Measurement",
            podcastId: pod3.id,
            podcastTitle: pod3.title,
            podcastArtworkUrl: artScience,
            enclosureUrl: "https://example.ch/audio/ep103-1.mp3",
            durationSecs: 2210,
            position: 1
        )
        context.insert(pl1)
        context.insert(plEp1)
        context.insert(plEp2)

        try? context.save()

        // 7. Active paused episode in MiniPlayerBar + synchronized dynamic podcast accent
        let activeEpisode = PlayableEpisode(
            podcastId: pod1.id,
            podcastTitle: pod1.title,
            podcastArtworkUrl: artDesign,
            episodeGuid: "https://example.ch/ep/101-3",
            episodeTitle: "Ep. 44: Borderless Warm Stone Surfaces & Tactile Rounded Display Type",
            enclosureUrl: "https://example.ch/audio/ep101-3.mp3",
            durationSecs: 2890,
            feedUrl: pod1.feedUrl
        )
        AudioManager.shared.currentEpisode = activeEpisode
        AudioManager.shared.playbackSource = .podcastFlow(podcastId: pod1.id)
        AudioManager.shared.currentTime = 865
        AudioManager.shared.duration = 2890
        AudioManager.shared.isPlaying = false
        AudioManager.shared.saveSavedProgress(
            for: activeEpisode.episodeGuid,
            time: 865,
            podcastId: pod1.id,
            durationSecs: 2890,
            updatedAt: anchorDate.addingTimeInterval(-1200),
            isSynced: true
        )

        if let url = URL(string: artDesign), let img = UIImage(contentsOfFile: url.path) {
            let palette = ArtworkColorExtractor.processImage(img)
            AudioManager.shared.currentPalette = palette
            PolarAccentStore.shared.setPodcastAccent(palette.resolvedAccent)
        }
    }

    // MARK: - Synthetic Editorial Podcast Artwork Generator (Zero Git Binary Bloat)

    private static func generateCoverArtwork(
        filename: String,
        in directory: URL,
        bgTop: (CGFloat, CGFloat, CGFloat),
        bgBottom: (CGFloat, CGFloat, CGFloat),
        accent: (CGFloat, CGFloat, CGFloat),
        ring: (CGFloat, CGFloat, CGFloat)
    ) -> String {
        let outURL = directory.appendingPathComponent(filename)
        #if canImport(CoreGraphics) && canImport(ImageIO)
        let size = 512
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return outURL.absoluteString
        }

        let topColor = CGColor(red: bgTop.0, green: bgTop.1, blue: bgTop.2, alpha: 1)
        let botColor = CGColor(red: bgBottom.0, green: bgBottom.1, blue: bgBottom.2, alpha: 1)
        if let grad = CGGradient(colorsSpace: colorSpace, colors: [topColor, botColor] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
        }

        let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
        // Swiss geometric acoustic rings
        ctx.setStrokeColor(CGColor(red: ring.0, green: ring.1, blue: ring.2, alpha: 0.22))
        ctx.setLineWidth(14)
        ctx.strokeEllipse(in: CGRect(x: center.x - 165, y: center.y - 165, width: 330, height: 330))

        ctx.setStrokeColor(CGColor(red: ring.0, green: ring.1, blue: ring.2, alpha: 0.50))
        ctx.setLineWidth(18)
        ctx.strokeEllipse(in: CGRect(x: center.x - 108, y: center.y - 108, width: 216, height: 216))

        // Crisp accent core circle
        ctx.setFillColor(CGColor(red: accent.0, green: accent.1, blue: accent.2, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: center.x - 46, y: center.y - 46, width: 92, height: 92))

        if let cgImage = ctx.makeImage(),
           let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, cgImage, nil)
            CGImageDestinationFinalize(dest)
        }
        #endif
        return outURL.absoluteString
    }
}
#endif
