import AppKit
import Sparkle

/// Scheduled offers stay in the menu until the user chooses to open Sparkle.
@MainActor
final class UpdateController: NSObject, @preconcurrency SPUStandardUserDriverDelegate, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController!
    private let offer = NSMenuItem(title: String(localized: "Update Available…"), action: nil, keyEquivalent: "")
    private let check = NSMenuItem(title: String(localized: "Check for Updates…"), action: nil, keyEquivalent: "")
    private let automatic = NSMenuItem(title: String(localized: "Automatically Check for Updates"), action: nil, keyEquivalent: "")
    private let install = NSMenuItem(title: String(localized: "Automatically Install Updates"), action: nil, keyEquivalent: "")
    var isBusy: () -> Bool = { false }
    var onPresentationChange: (Bool) -> Void = { _ in }

    func configure(menu: NSMenu, options: NSMenu) {
        guard Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        offer.isHidden = true
        for item in [offer, check, automatic, install] { item.target = self }
        offer.action = #selector(checkNow)
        check.action = #selector(checkNow)
        automatic.action = #selector(toggleChecks)
        install.action = #selector(toggleInstallation)
        menu.insertItem(offer, at: 0)
        options.insertItem(.separator(), at: 0)
        options.insertItem(install, at: 0)
        options.insertItem(automatic, at: 0)
        options.insertItem(check, at: 0)
        controller.startUpdater()
        refresh()
    }

    func refresh() {
        guard let updater = controller?.updater else { return }
        let enabled = updater.automaticallyChecksForUpdates
        automatic.state = enabled ? .on : .off
        install.state = enabled && updater.automaticallyDownloadsUpdates ? .on : .off
        install.isHidden = !enabled
        install.isEnabled = !isBusy() && updater.allowsAutomaticUpdates
        check.isEnabled = !isBusy() && updater.canCheckForUpdates
        offer.isEnabled = check.isEnabled
    }

    @objc private func checkNow() {
        guard !isBusy(), controller.updater.canCheckForUpdates else { return }
        onPresentationChange(true)
        controller.checkForUpdates(nil)
        if !controller.updater.sessionInProgress { onPresentationChange(false) }
    }

    @objc private func toggleChecks() {
        let updater = controller.updater
        if updater.automaticallyChecksForUpdates { updater.automaticallyDownloadsUpdates = false }
        updater.automaticallyChecksForUpdates.toggle()
        refresh()
    }

    @objc private func toggleInstallation() {
        let updater = controller.updater
        guard updater.automaticallyChecksForUpdates, updater.allowsAutomaticUpdates else { return }
        updater.automaticallyDownloadsUpdates.toggle()
        refresh()
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        offer.isHidden = handleShowingUpdate
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        offer.isHidden = true
        onPresentationChange(false)
    }
}
