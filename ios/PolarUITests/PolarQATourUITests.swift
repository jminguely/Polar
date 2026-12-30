import XCTest

/// Helvet Visual QA & Flow Tour for Polar (iPhone & iPad).
/// Exercises real user taps across every core screen using isolated `--helvet-qa-*` fixtures
/// and writes crisp labeled PNG screenshots for visual inspection and HTML contact-sheet generation.
@MainActor
final class PolarQATourUITests: XCTestCase {
    private var outputDir: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        if let dir = ProcessInfo.processInfo.environment["HELVET_QA_OUT_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            outputDir = url
        }
    }

    func test01_seededTour() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--helvet-qa-seed"]
        app.launch()

        // 01: What's New (My Flow + New Releases + Floating MiniPlayer)
        let firstRelease = app.otherElements["helvet.inbox.release.0"]
        let firstFlow = app.buttons["helvet.inbox.flow.0"]
        XCTAssertTrue(
            firstFlow.waitForExistence(timeout: 12) || firstRelease.waitForExistence(timeout: 4),
            "Seeded inbox content should appear"
        )
        settle()
        capture("01_inbox")

        // 02: Full-Screen Now Playing Modal (tapped from MiniPlayer)
        let miniPlayerOpen = app.buttons["helvet.miniplayer.open"]
        if miniPlayerOpen.waitForExistence(timeout: 4) && miniPlayerOpen.isHittable {
            miniPlayerOpen.tap()
            let dismissPlayer = app.buttons["helvet.nowPlaying.dismiss"]
            if dismissPlayer.waitForExistence(timeout: 6) {
                settle()
                capture("02_now_playing")
                dismissPlayer.tap()
                settle()
            }
        }

        // 03: Settings Sheet
        let settingsBtn = app.buttons["helvet.inbox.settings"]
        if settingsBtn.waitForExistence(timeout: 4) && settingsBtn.isHittable {
            settingsBtn.tap()
            let doneBtn = app.buttons["helvet.settings.done"]
            if doneBtn.waitForExistence(timeout: 6) {
                settle()
                capture("03_settings")
                doneBtn.tap()
                settle()
            }
        }

        // 04: Library — Subscriptions Grid + Custom Pill Switcher
        tapTab("Library", in: app)
        let firstPodcast = app.buttons["helvet.library.podcast.0"]
        XCTAssertTrue(firstPodcast.waitForExistence(timeout: 8), "Seeded library podcasts should appear")
        settle()
        capture("04_library")

        // 05: Podcast Detail — Flow Tab + Native Back Button
        firstPodcast.tap()
        let sortBtn = app.buttons["helvet.podcast.sortOrder"]
        XCTAssertTrue(sortBtn.waitForExistence(timeout: 8), "Podcast detail should push")
        settle()
        capture("05_podcast_detail")

        // 05b: Episode Detail Sheet (tapped from first Continue Listening card)
        let firstEpisode = app.buttons["helvet.podcast.episode.0"]
        if firstEpisode.waitForExistence(timeout: 4) && firstEpisode.isHittable {
            firstEpisode.tap()
            let detailDone = app.buttons["helvet.episodeDetail.done"]
            if detailDone.waitForExistence(timeout: 6) {
                settle()
                capture("05b_episode_detail")
                detailDone.tap()
                settle()
            }
        }
        navigateBack(in: app)

        // 06: Library — Playlists (via custom HelvetPillSwitcher)
        let playlistsTab = app.buttons["helvet.library.switcher.playlists"]
        if playlistsTab.waitForExistence(timeout: 4) {
            playlistsTab.tap()
            settle()
            capture("06_playlists")
        }

        // 07: Up Next Queue
        tapTab("Queue", in: app)
        let firstQueueRow = app.otherElements["helvet.queue.row.0"]
        let reorderBtn = app.buttons["helvet.queue.reorder"]
        XCTAssertTrue(
            firstQueueRow.waitForExistence(timeout: 6) || reorderBtn.waitForExistence(timeout: 4),
            "Seeded queue should appear"
        )
        settle()
        capture("07_queue")

        // 08: Listening Journal (Compact Interactive Stat Tiles + Typographic Filter Strip)
        tapTab("Journal", in: app)
        let statsTile = app.buttons["helvet.journal.statsTile"]
        XCTAssertTrue(statsTile.waitForExistence(timeout: 8), "Seeded journal should appear")
        settle()
        capture("08_journal")

        // 09: Listening Insights Dashboard Sheet
        statsTile.tap()
        let statsDone = app.buttons["helvet.stats.done"]
        XCTAssertTrue(statsDone.waitForExistence(timeout: 8), "Stats dashboard should present")
        settle()
        capture("09_stats")
        statsDone.tap()
        settle()

        // 10: Discover Tab
        tapTab("Discover", in: app)
        let addRSS = app.buttons["helvet.discover.addRSS"]
        XCTAssertTrue(addRSS.waitForExistence(timeout: 6), "Discover tab should appear")
        settle()
        capture("10_discover")
    }

    func test02_emptyState() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--helvet-qa-empty"]
        app.launch()

        let emptyState = app.otherElements["helvet.inbox.emptyState"]
        let emptyHeading = app.staticTexts["All Caught Up"]
        XCTAssertTrue(
            emptyState.waitForExistence(timeout: 10) || emptyHeading.waitForExistence(timeout: 4),
            "Empty inbox state should appear"
        )
        settle()
        capture("11_empty_inbox")
    }

    func test03_inboxFlowEpisodeToPodcastDetail() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--helvet-qa-seed"]
        app.launch()

        // 1. Open episode from My Flow in Inbox
        let firstFlow = app.buttons["helvet.inbox.flow.0"]
        XCTAssertTrue(firstFlow.waitForExistence(timeout: 12), "First My Flow card should appear")
        firstFlow.tap()

        // 2. Tap podcast link inside EpisodeDetailSheet
        let podcastLink = app.buttons["helvet.episodeDetail.podcastLink"]
        XCTAssertTrue(podcastLink.waitForExistence(timeout: 6), "Podcast link should appear in EpisodeDetailSheet")
        podcastLink.tap()

        // 3. Verify PodcastDetailView opens without crashing
        let sortBtn = app.buttons["helvet.podcast.sortOrder"]
        XCTAssertTrue(sortBtn.waitForExistence(timeout: 8), "PodcastDetailView should open")
        settle()

        // 4. Open an episode from PodcastDetailView and tap its podcast link
        let firstEpisode = app.buttons["helvet.podcast.episode.0"]
        XCTAssertTrue(firstEpisode.waitForExistence(timeout: 6), "First episode in PodcastDetailView should appear")
        firstEpisode.tap()

        let detailDone = app.buttons["helvet.episodeDetail.done"]
        let nestedPodcastLink = app.buttons["helvet.episodeDetail.podcastLink"]
        XCTAssertTrue(nestedPodcastLink.waitForExistence(timeout: 6), "Nested EpisodeDetailSheet podcast link should appear")
        nestedPodcastLink.tap()
        settle()
        XCTAssertFalse(detailDone.exists, "EpisodeDetailSheet should dismiss back to PodcastDetailView instead of pushing recursively")
        XCTAssertTrue(sortBtn.waitForExistence(timeout: 4) && sortBtn.isHittable, "PodcastDetailView should remain visible")

        // 5. Navigate back to Inbox
        navigateBack(in: app)
        XCTAssertTrue(firstFlow.waitForExistence(timeout: 6), "Should return cleanly to Inbox")

        // 6. Open episode from New Releases -> EpisodeDetailSheet -> PodcastDetailView -> back
        let firstReleaseOpen = app.buttons["helvet.inbox.release.open.0"]
        XCTAssertTrue(firstReleaseOpen.waitForExistence(timeout: 6), "First New Releases episode button should appear")
        firstReleaseOpen.tap()

        XCTAssertTrue(podcastLink.waitForExistence(timeout: 6), "Podcast link should appear in New Releases EpisodeDetailSheet")
        podcastLink.tap()

        XCTAssertTrue(sortBtn.waitForExistence(timeout: 8), "PodcastDetailView should open from New Releases episode")
        settle()

        navigateBack(in: app)
        XCTAssertTrue(firstReleaseOpen.waitForExistence(timeout: 6), "Should return cleanly to Inbox from New Releases podcast")
    }

    // MARK: - Helpers

    private func tapTab(_ title: String, in app: XCUIApplication) {
        let tabBarButton = app.tabBars.buttons[title]
        if tabBarButton.waitForExistence(timeout: 3) {
            tabBarButton.tap()
            return
        }
        // iPadOS 18+ renders TabView as a top floating segmented bar
        let topBarButton = app.buttons[title].firstMatch
        if topBarButton.waitForExistence(timeout: 4) {
            topBarButton.tap()
        }
    }

    private func navigateBack(in app: XCUIApplication) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.waitForExistence(timeout: 3) && back.isHittable {
            back.tap()
            settle()
        }
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.45))
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()

        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        if let outputDir {
            let fileURL = outputDir.appendingPathComponent("\(name).png")
            try? screenshot.pngRepresentation.write(to: fileURL, options: .atomic)
        }
    }
}
