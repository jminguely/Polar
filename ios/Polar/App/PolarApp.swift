import SwiftUI
import SwiftData
import BackgroundTasks
import UIKit
import os

public final class PolarAppDelegate: NSObject, UIApplicationDelegate {
    public func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return true
        }
        #endif
        application.registerForRemoteNotifications()
        return true
    }

    public func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { @MainActor in
            let handled = await PlaybackSyncManager.shared.handleRemoteNotification(userInfo: userInfo)
            completionHandler(handled ? .newData : .noData)
        }
    }
}

@main
public struct PolarApp: App {
    @UIApplicationDelegateAdaptor(PolarAppDelegate.self) private var appDelegate

    public let sharedModelContainer: ModelContainer

    public static let cloudKitContainerIdentifier = "iCloud.ch.minguely.polar"

    public init() {
        HelvetTheme.appAccent = .cobalt

        #if DEBUG
        let qaConfig = HelvetQALaunchConfig.current
        if qaConfig.isActive {
            sharedModelContainer = HelvetQAFixtures.makeContainer(seedMode: qaConfig.seedMode)
            return
        }
        #endif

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

        // Prefer iCloud Private CloudKit sync when iCloud is signed in & entitled;
        // gracefully fall back to local store otherwise (e.g. Simulator without iCloud account).
        if FileManager.default.ubiquityIdentityToken != nil {
            let cloudConfig = ModelConfiguration(
                "PolarCloudKitV2",
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .private(Self.cloudKitContainerIdentifier)
            )
            if let container = try? ModelContainer(for: schema, configurations: [cloudConfig]) {
                sharedModelContainer = container
                registerBackgroundFeedRefresh()
                return
            }
        }

        let localFallback = ModelConfiguration(
            "PolarCloudKitV2Local",
            schema: schema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .none
        )
        do {
            sharedModelContainer = try ModelContainer(for: schema, configurations: [localFallback])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }

        registerBackgroundFeedRefresh()
    }

    private func registerBackgroundFeedRefresh() {
        #if !targetEnvironment(macCatalyst)
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: "ch.minguely.polar.refresh",
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Self.scheduleBackgroundFeedRefresh()
            let container = sharedModelContainer
            let work = Task { @MainActor in
                let ctx = container.mainContext
                await SyncManager.shared.sync(modelContext: ctx, force: true)
                refreshTask.setTaskCompleted(success: true)
            }
            refreshTask.expirationHandler = {
                work.cancel()
            }
        }
        Self.scheduleBackgroundFeedRefresh()
        #endif
    }

    public static func scheduleBackgroundFeedRefresh() {
        #if !targetEnvironment(macCatalyst)
        let request = BGAppRefreshTaskRequest(identifier: "ch.minguely.polar.refresh")
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60) // ~1 hour
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    public var body: some Scene {
        WindowGroup {
            ContentView()
                #if targetEnvironment(macCatalyst)
                .onAppear {
                    Self.configureMacWindowScenes()
                    _ = MacUpdaterService.shared
                }
                .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification)) { _ in
                    Self.configureMacWindowScenes()
                }
                #endif
                #if DEBUG && targetEnvironment(macCatalyst)
                .task {
                    if let captureDir = HelvetQALaunchConfig.current.macCaptureDirectory {
                        await HelvetMacQACaptureRunner.run(outputDirectory: captureDir)
                        exit(0)
                    }
                }
                #endif
        }
        .modelContainer(sharedModelContainer)
        #if targetEnvironment(macCatalyst)
        .windowResizability(.automatic)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    MacUpdaterService.shared.checkForUpdates()
                }
                .disabled(!MacUpdaterService.shared.isAvailable)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    NotificationCenter.default.post(name: Notification.Name("PolarOpenSettings"), object: nil)
                }
                .keyboardShortcut(",", modifiers: [.command])
            }
            CommandMenu("Playback") {
                Button("Play / Pause") {
                    AudioManager.shared.togglePlayPause()
                }
                .keyboardShortcut("p", modifiers: [.command])

                Button("Skip Backward 15s") {
                    AudioManager.shared.skipBackward(seconds: 15)
                }
                .keyboardShortcut("[", modifiers: [.command])

                Button("Skip Forward 30s") {
                    AudioManager.shared.skipForward(seconds: 30)
                }
                .keyboardShortcut("]", modifiers: [.command])
            }
        }
        #endif
    }

    #if targetEnvironment(macCatalyst)
    private static let windowLogger = Logger(subsystem: "ch.minguely.polar", category: "window")

    @MainActor
    private static func configureMacWindowScenes() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            if let restrictions = windowScene.sizeRestrictions {
                let beforeMin = restrictions.minimumSize
                let beforeMax = restrictions.maximumSize
                let beforeFS = restrictions.allowsFullScreen
                restrictions.minimumSize = CGSize(width: 820, height: 560)
                restrictions.maximumSize = CGSize(
                    width: CGFloat.greatestFiniteMagnitude,
                    height: CGFloat.greatestFiniteMagnitude
                )
                restrictions.allowsFullScreen = true
                windowLogger.info(
                    "Mac window restrictions updated: before=(\(beforeMin.width, privacy: .public)x\(beforeMin.height, privacy: .public) .. \(beforeMax.width, privacy: .public)x\(beforeMax.height, privacy: .public), fs=\(beforeFS, privacy: .public)) after=(\(restrictions.minimumSize.width, privacy: .public)x\(restrictions.minimumSize.height, privacy: .public) .. \(restrictions.maximumSize.width, privacy: .public)x\(restrictions.maximumSize.height, privacy: .public), fs=\(restrictions.allowsFullScreen, privacy: .public))"
                )
            }
        }
    }
    #endif
}
