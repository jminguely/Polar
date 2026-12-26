import SwiftUI
import SwiftData

@main
public struct PolarApp: App {
    public let sharedModelContainer: ModelContainer

    public init() {
        HelvetTheme.appAccent = .cyan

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
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            sharedModelContainer = try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }

    public var body: some Scene {
        WindowGroup {
            ContentView()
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
        .defaultSize(width: 1180, height: 780)
        .commands {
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
}
