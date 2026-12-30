#if targetEnvironment(macCatalyst)
import Foundation
import Observation

@MainActor
@Observable
public final class MacUpdaterService {
    public static let shared = MacUpdaterService()

    public private(set) var isAvailable: Bool = false

    @ObservationIgnored private var loadedBundle: Bundle?
    @ObservationIgnored private var bridgeInstance: NSObject?

    private init() {
        #if DEBUG
        if HelvetQALaunchConfig.current.isActive {
            return
        }
        #endif
        loadPluginIfNeeded()
    }

    private func loadPluginIfNeeded() {
        guard bridgeInstance == nil else { return }
        guard let plugInsURL = Bundle.main.builtInPlugInsURL else { return }
        let bundleURL = plugInsURL.appendingPathComponent("PolarSparklePlugin.bundle")
        guard let bundle = Bundle(url: bundleURL) else { return }

        do {
            try bundle.loadAndReturnError()
            guard let principalClass = bundle.principalClass as? NSObject.Type else { return }
            let instance = principalClass.init()
            self.loadedBundle = bundle
            self.bridgeInstance = instance
            self.isAvailable = true
        } catch {
            print("Failed to load PolarSparklePlugin: \(error)")
        }
    }

    public func checkForUpdates() {
        loadPluginIfNeeded()
        guard let bridge = bridgeInstance else { return }
        let selector = NSSelectorFromString("checkForUpdates")
        if bridge.responds(to: selector) {
            _ = bridge.perform(selector)
        }
    }
}
#endif
