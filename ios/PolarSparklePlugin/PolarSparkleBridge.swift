import AppKit
import Foundation
import Sparkle

@objc(PolarSparkleBridge)
public final class PolarSparkleBridge: NSObject {
    private var controller: SPUStandardUpdaterController?

    @objc public override init() {
        super.init()
        let args = ProcessInfo.processInfo.arguments
        let isQA = args.contains("--helvet-qa-capture")
            || args.contains("--helvet-qa-seed")
            || args.contains("--helvet-qa-empty")
        guard !isQA else { return }

        self.controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    @objc public func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    @objc public var canCheckForUpdates: Bool {
        controller?.updater.canCheckForUpdates ?? false
    }
}
