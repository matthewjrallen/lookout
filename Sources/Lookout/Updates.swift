import AppKit
import LookoutCore
import Observation
import Sparkle

@MainActor @Observable
final class Updates: NSObject {
    @ObservationIgnored private var controller: SPUStandardUpdaterController!
    @ObservationIgnored private var enabledObservation: NSKeyValueObservation?
    @ObservationIgnored private var availabilityObservation: NSKeyValueObservation?
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored var bringForward: (() -> Void)?

    private(set) var automatic = true
    private(set) var canCheck = false

    init(preferences: Preferences) {
        self.preferences = preferences
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        enabledObservation = controller.updater.observe(\.automaticallyChecksForUpdates, options: [.initial, .new]) {
            [weak self] updater, _ in
            let value = updater.automaticallyChecksForUpdates
            Task { @MainActor [weak self] in self?.automatic = value }
        }
        availabilityObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) {
            [weak self] updater, _ in
            let value = updater.canCheckForUpdates
            Task { @MainActor [weak self] in self?.canCheck = value }
        }
    }

    func start() { controller.startUpdater() }

    func setAutomatic(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }

    func channelChanged() { controller.updater.resetUpdateCycle() }

    func check() {
        bringForward?()
        controller.checkForUpdates(nil)
    }
}

extension Updates: SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        preferences.includesPreReleases ? ["stable", "prerelease"] : ["stable"]
    }

    func standardUserDriverWillShowModalAlert() { bringForward?() }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if handleShowingUpdate { bringForward?() }
    }
}
