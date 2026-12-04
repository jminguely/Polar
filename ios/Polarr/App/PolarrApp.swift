import SwiftUI
import SwiftData

@main
public struct PolarrApp: App {
    public let sharedModelContainer: ModelContainer

    public init() {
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
                .preferredColorScheme(.dark)
        }
        .modelContainer(sharedModelContainer)
        #if targetEnvironment(macCatalyst)
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    NotificationCenter.default.post(name: Notification.Name("PolarrOpenSettings"), object: nil)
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
