#if DEBUG && targetEnvironment(macCatalyst)
import Foundation
import SwiftData
import SwiftUI
import UIKit

/// Self-driving macOS (Mac Catalyst) Visual QA screenshot capture runner.
/// Renders each Polar screen inside an offscreen `UIWindow` in both Light and Dark mode
/// (zero Accessibility or Screen Recording permissions required), writes PNGs into
/// `<outputDirectory>/mac_light/` and `<outputDirectory>/mac_dark/`, and exits cleanly.
@MainActor
public enum HelvetMacQACaptureRunner {
    private static let windowSize = CGSize(width: 1320, height: 840)

    public static func run(outputDirectory: String) async {
        let baseURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        let fm = FileManager.default

        let themes: [(folder: String, scheme: ColorScheme, style: UIUserInterfaceStyle)] = [
            ("mac_light", .light, .light),
            ("mac_dark", .dark, .dark)
        ]

        for theme in themes {
            let dirURL = baseURL.appendingPathComponent(theme.folder, isDirectory: true)
            try? fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
            await captureSuite(into: dirURL, scheme: theme.scheme, style: theme.style)
        }
    }

    private static func captureSuite(
        into directory: URL,
        scheme: ColorScheme,
        style: UIUserInterfaceStyle
    ) async {
        let richContainer = HelvetQAFixtures.makeContainer(seedMode: .rich)

        // 01: What's New (My Flow + New Releases + MiniPlayer + Mac Rail)
        await render(
            ContentView(initialTab: .inbox)
                .modelContainer(richContainer),
            size: windowSize,
            scheme: scheme,
            style: style,
            to: directory.appendingPathComponent("01_inbox.png")
        )

        // 01b: Cross-Device Handoff Bar ("Playing on iPhone -> Listen Here")
        let previousLocal = AudioManager.shared.currentEpisode
        let previousPlaying = AudioManager.shared.isPlaying
        AudioManager.shared.isPlaying = false
        PlaybackSyncManager.shared.remoteSession = RemotePlaybackSession(
            from: APIPlaybackSessionData(
                device_id: "ios-qa-iphone",
                device_name: "iPhone",
                device_platform: "ios",
                podcast_id: 1,
                podcast_title: "Design Matters & Swiss Typography Conversations",
                podcast_artwork_url: previousLocal?.podcastArtworkUrl,
                feed_url: nil,
                episode_guid: "qa-dm-ep44",
                episode_title: "Ep. 44: Borderless Warm Stone Surfaces & Tactile Rounded Display Type",
                enclosure_url: "https://example.com/dm44.mp3",
                episode_link: nil,
                position_secs: 865,
                live_position_secs: 865,
                duration_secs: 2890,
                playback_rate: 1.2,
                is_playing: true,
                playback_source: "queue",
                updated_at: SyncManager.formatISO8601(Date())
            )
        )
        await render(
            ContentView(initialTab: .inbox)
                .modelContainer(richContainer),
            size: windowSize,
            scheme: scheme,
            style: style,
            to: directory.appendingPathComponent("01b_handoff.png")
        )
        PlaybackSyncManager.shared.remoteSession = nil
        AudioManager.shared.isPlaying = previousPlaying

        // 02: Library Subscriptions Grid + Mac Rail
        await render(
            ContentView(initialTab: .library)
                .modelContainer(richContainer),
            size: windowSize,
            scheme: scheme,
            style: style,
            to: directory.appendingPathComponent("02_library.png")
        )

        // 03: Podcast Detail (Flow tab with Resume Card + Up Next)
        if let firstPod = try? richContainer.mainContext.fetch(FetchDescriptor<PodcastItem>()).sorted(by: { $0.id < $1.id }).first {
            await render(
                NavigationStack {
                    PodcastDetailView(podcast: firstPod)
                }
                .tint(HelvetTheme.inkPrimary)
                .modelContainer(richContainer),
                size: windowSize,
                scheme: scheme,
                style: style,
                to: directory.appendingPathComponent("03_podcast_detail.png")
            )

            if let firstEp = EpisodeCacheManager.shared.getCachedEpisodes(for: firstPod.id, allowDiskRead: false)?.first {
                await render(
                    EpisodeDetailSheet(podcast: firstPod, episode: firstEp)
                        .tint(HelvetTheme.inkPrimary)
                        .modelContainer(richContainer),
                    size: CGSize(width: 540, height: 760),
                    scheme: scheme,
                    style: style,
                    to: directory.appendingPathComponent("03b_episode_detail.png")
                )
            }
        }

        // 04: Up Next Queue + Mac Rail
        await render(
            ContentView(initialTab: .queue)
                .modelContainer(richContainer),
            size: windowSize,
            scheme: scheme,
            style: style,
            to: directory.appendingPathComponent("04_queue.png")
        )

        // 05: Listening Journal + Compact Interactive Stat Tiles + Mac Rail
        await render(
            ContentView(initialTab: .journal)
                .modelContainer(richContainer),
            size: windowSize,
            scheme: scheme,
            style: style,
            to: directory.appendingPathComponent("05_journal.png")
        )

        // 06: Listening Insights Dashboard
        await render(
            StatsDashboardView()
                .tint(HelvetTheme.inkPrimary)
                .modelContainer(richContainer),
            size: CGSize(width: 780, height: 820),
            scheme: scheme,
            style: style,
            to: directory.appendingPathComponent("06_stats.png")
        )

        // 07: Discover + Mac Rail
        await render(
            ContentView(initialTab: .search)
                .modelContainer(richContainer),
            size: windowSize,
            scheme: scheme,
            style: style,
            to: directory.appendingPathComponent("07_discover.png")
        )

        // 08: Settings + Mac Rail
        await render(
            ContentView(initialTab: .settings)
                .modelContainer(richContainer),
            size: windowSize,
            scheme: scheme,
            style: style,
            to: directory.appendingPathComponent("08_settings.png")
        )

        // 09: Empty State (also verifies empty categories hidden in Mac Rail)
        let emptyContainer = HelvetQAFixtures.makeContainer(seedMode: .empty)
        await render(
            ContentView(initialTab: .inbox)
                .modelContainer(emptyContainer),
            size: windowSize,
            scheme: scheme,
            style: style,
            to: directory.appendingPathComponent("09_empty_inbox.png")
        )
    }

    private static func render<V: View>(
        _ view: V,
        size: CGSize,
        scheme: ColorScheme,
        style: UIUserInterfaceStyle,
        to url: URL
    ) async {
        let rootView = view
            .environment(\.colorScheme, scheme)
            .preferredColorScheme(scheme)
            .frame(width: size.width, height: size.height)

        let controller = UIHostingController(rootView: rootView)
        controller.overrideUserInterfaceStyle = style
        controller.view.frame = CGRect(origin: .zero, size: size)
        controller.view.backgroundColor = style == .dark
            ? UIColor(red: 0.043, green: 0.043, blue: 0.047, alpha: 1)
            : UIColor.white

        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = controller
        window.isHidden = false
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(90))
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
        }

        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            controller.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        if let png = image.pngData() {
            try? png.write(to: url, options: .atomic)
        }

        window.isHidden = true
        window.rootViewController = nil
    }
}
#endif
