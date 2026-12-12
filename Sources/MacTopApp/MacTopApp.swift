import AppKit
import ApplicationServices
import MacTopCore
import MacTopSystem
import ServiceManagement

@main
enum MacTopApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if let icon = MacTopIcon.applicationImage { app.applicationIconImage = icon }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    let statusMenu = NSMenu()
    private let profileItem = NSMenuItem()
    private let messageItem = NSMenuItem()
    private lazy var permissionItem = command(String(localized: "Allow Accessibility…"), #selector(openAccessibilitySettings), symbol: "accessibility")
    private lazy var restoreItem = command(String(localized: "Restore Now"), #selector(restore), symbol: "arrow.counterclockwise")
    private lazy var saveItem = command(String(localized: "Save This Layout…"), #selector(saveDistribution(_:)), symbol: "square.and.arrow.down")
    private lazy var automaticItem = command(String(localized: "Automatic Restoration"), #selector(toggleAutomatic))
    private let optionsMenu = NSMenu()
    private var menuIsOpen = false
    private var coordinator: LayoutCoordinator!
    private let overlay = RestorationOverlayController()
    private let notice = RestorationNotice()
    private var displayedFailure: LayoutCoordinator.Retry?
    private let updates = UpdateController()
    private lazy var loginItem = command(String(localized: "Open at Login"), #selector(toggleLogin))
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let automaticKey = "automaticRestorationEnabled"
    private var awaitingAccessibility = false
    private let hasAccessibility: () -> Bool
    private let requestAccessibility: @MainActor (MacWindowSystem) -> Void

    init(coordinator: LayoutCoordinator? = nil, hasAccessibility: @escaping () -> Bool = AXIsProcessTrusted,
         requestAccessibility: @escaping @MainActor (MacWindowSystem) -> Void = { $0.requestAccessibilityPermission() }) {
        self.coordinator = coordinator
        self.hasAccessibility = hasAccessibility
        self.requestAccessibility = requestAccessibility
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let system = MacWindowSystem()
        let store = ProfileStore()
        coordinator = coordinator ?? LayoutCoordinator(dependencies: .init(
            snapshot: { try await system.snapshot() },
            displaySnapshot: { try await system.displaySnapshot() },
            move: { try await system.moveAndObserve($0, expectedTopology: $1) },
            load: { try store.load($0) },
            save: { try store.save($0) },
            makeDesktopRecoverySession: { allowExtraOpeningWait in
                let session = system.makeDesktopRecoverySession(allowExtraOpeningWait: allowExtraOpeningWait)
                return .init(
                    addOrdinaryDesktop: { try await session.addOrdinaryDesktop(displayID: $0, expected: $1) },
                    placeOrdinaryDesktop: { try await session.placeOrdinaryDesktop($0, expected: $1) },
                    finish: { try await session.finish() }
                )
            },
            loadDesktopRegistry: { try store.loadDesktopRegistry(profile: $0, role: $1) },
            saveDesktopRegistry: { try store.saveDesktopRegistry($0, profile: $1) },
            physicalDisplaysMatch: system.physicalDisplaysMatch,
            pointerIsBusy: PointerActivity.isBusy
        ), automaticEnabled: UserDefaults.standard.bool(forKey: automaticKey))
        coordinator.onChange = { [weak self] in
            guard let self else { return }
            self.overlay.update(phase: self.coordinator.restorationPhase, profileName: self.profileName, activity: self.coordinator.activity)
            self.updateFailureNotice()
            if self.menuIsOpen { self.updateMenuItems() }
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = MacTopIcon.statusImage()
        if item.button?.image == nil { item.button?.title = "MacTop" }
        item.button?.toolTip = String(localized: "MacTop · Window layouts")
        configureMenu()
        updates.isBusy = { [weak self] in
            guard let self else { return true }
            return self.coordinator.isBusy || self.coordinator.presentingUpdate
        }
        updates.onPresentationChange = { [weak self] in self?.coordinator.setPresentingUpdate($0) }
        updates.configure(menu: statusMenu, options: optionsMenu)
        item.menu = statusMenu

        awaitingAccessibility = !hasAccessibility()
        if awaitingAccessibility {
            let center = NSWorkspace.shared.notificationCenter
            let observer = center.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] event in
                let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == "com.apple.systempreferences" else { return }
                MainActor.assumeIsolated { self?.checkForAccessibilityGrant() }
            }
            observers.append((center, observer))
            requestAccessibility(system)
        } else {
            startMonitoringDisplays()
        }
    }

    private func updateFailureNotice() {
        let failure = coordinator.isBusy ? nil : coordinator.retry
        guard failure != displayedFailure else { return }
        displayedFailure = failure
        guard let failure else { notice.dismiss(); return }
        notice.show { [weak self] in self?.coordinator.retryRestoration(failure) }
    }

    private func checkForAccessibilityGrant() {
        guard awaitingAccessibility, hasAccessibility() else { return }
        awaitingAccessibility = false
        startMonitoringDisplays()
    }

    private func startMonitoringDisplays() {
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification, .screensChanged)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification, .willSleep)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification, .didWake)
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"), .locked)
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked"), .unlocked)
        coordinator.start()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ event: LayoutCoordinator.Event) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.coordinator.receive(event)
            }
        }
        observers.append((center, observer))
    }

    private func configureMenu() {
        statusMenu.autoenablesItems = false
        statusMenu.delegate = self
        statusMenu.minimumWidth = 310
        profileItem.isEnabled = false
        messageItem.isEnabled = false
        optionsMenu.autoenablesItems = false
        optionsMenu.items = [
            loginItem, .separator(),
            command(String(localized: "Open Profiles Folder"), #selector(openProfiles), symbol: "folder"),
            .separator(), command(String(localized: "About MacTop…"), #selector(about), symbol: "info.circle")
        ]
        let options = NSMenuItem(title: String(localized: "More Options"), action: nil, keyEquivalent: "")
        options.submenu = optionsMenu
        statusMenu.items = [
            .sectionHeader(title: String(localized: "Detected Profile")), profileItem, messageItem, .separator(),
            permissionItem, restoreItem, saveItem, .separator(), automaticItem, .separator(),
            options, .separator(), command(String(localized: "Quit MacTop"), #selector(quit), key: "q")
        ]
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        checkForAccessibilityGrant()
        updateMenuItems()
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
    }

    private func updateMenuItems() {
        let needsAccess = awaitingAccessibility || !hasAccessibility()
        let busy = coordinator.isBusy || coordinator.presentingUpdate
        if profileItem.title != profileName {
            profileItem.title = profileName
            profileItem.attributedTitle = NSAttributedString(string: profileName, attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.labelColor
            ])
        }
        profileItem.subtitle = screenInfo

        let last = coordinator.lastRestorationResult.flatMap { $0.topology == coordinator.detectedTopology ? $0 : nil }
        var message: String? = coordinator.status
        var note: String?
        if needsAccess {
            message = String(localized: "Allow Accessibility to save and restore windows.")
        } else if coordinator.lacksExternalProfile, message == LayoutCoordinator.missingExternalProfile {
            message = nil
        } else if let last, !coordinator.lacksExternalProfile {
            if last.summary == coordinator.status && !last.showsInMenu {
                message = nil
            } else if !busy && last.showsInMenu {
                note = last.summary == coordinator.status ? last.details.first : String(localized: "Last restoration · \(last.summary)")
            }
        }
        if messageItem.title != (message ?? "") || messageItem.subtitle != note {
            messageItem.title = message ?? ""
            messageItem.subtitle = note
            messageItem.view = message.map { Self.messageView(status: $0, note: note) }
        }
        messageItem.isHidden = message == nil
        permissionItem.isHidden = !needsAccess
        restoreItem.isEnabled = !needsAccess && !busy && !coordinator.lacksExternalProfile
        let topology = coordinator.detectedTopology
        saveItem.title = coordinator.detectedProfileName.map { String(localized: "Save Layout for \($0)…") }
            ?? String(localized: "Save This Layout…")
        saveItem.representedObject = topology
        saveItem.isEnabled = !needsAccess && !busy && topology != nil
        automaticItem.isEnabled = !needsAccess || coordinator.automaticEnabled
        automaticItem.state = coordinator.automaticEnabled ? .on : .off
        for entry in optionsMenu.items where !entry.isSeparatorItem { entry.isEnabled = !busy }
        updates.refresh()
        let login = SMAppService.mainApp.status
        loginItem.state = login == .enabled ? .on : .off
        loginItem.title = login == .requiresApproval
            ? String(localized: "Approve Open at Login…") : String(localized: "Open at Login")
    }

    private static func messageView(status: String, note: String?) -> NSView {
        let text = [status, note].compactMap { $0 }.joined(separator: "\n")
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.maximumNumberOfLines = 3
        label.cell?.truncatesLastVisibleLine = true
        label.preferredMaxLayoutWidth = 278
        let height = ceil(label.fittingSize.height)
        let row = NSView(frame: NSRect(x: 0, y: 0, width: 310, height: height + 6))
        label.frame = NSRect(x: 14, y: 3, width: 278, height: height)
        row.addSubview(label)
        return row
    }

    private func command(_ title: String, _ action: Selector, key: String = "", symbol: String? = nil) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        if let symbol {
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        }
        return entry
    }

    private var profileName: String {
        coordinator.detectedProfileName ?? (coordinator.isBusy
            ? String(localized: "Checking display setup…") : String(localized: "Profile not detected"))
    }

    private var screenInfo: String? {
        guard let topology = coordinator.detectedTopology, let count = coordinator.detectedDesktopCount else { return nil }
        let desktops = count == 1 ? String(localized: "\(count) desktop") : String(localized: "\(count) desktops")
        if case let .external(displayID) = topology {
            let state = coordinator.lacksExternalProfile ? String(localized: "No saved profile") : String(localized: "2 displays")
            return String(localized: "\(state) · \(desktops) · ID \(String(displayID.suffix(6)))")
        }
        let displayCount = topology.displayRoles.count
        let displays = displayCount == 1 ? String(localized: "1 display") : String(localized: "\(displayCount) displays")
        let state = coordinator.lacksExternalProfile ? [String(localized: "No saved profile")] : []
        return ([displays, desktops] + state).joined(separator: " · ")
    }

    @objc private func saveDistribution(_ sender: NSMenuItem) {
        guard let topology = sender.representedObject as? ProfileTopology,
              let profileName = coordinator.detectedProfileName,
              !coordinator.isBusy, coordinator.detectedTopology == topology else { return }
        let message = coordinator.lacksExternalProfile
            ? String(localized: "This saves the current layout as a new profile for this display setup.")
            : String(localized: "This saves the current layout and replaces any existing profile for this display setup.")
        let confirmation = makeAlert(title: String(localized: "Save for \(profileName)"), message: message)
        confirmation.addButton(withTitle: String(localized: "Save Layout"))
        confirmation.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        NSApplication.shared.activate(ignoringOtherApps: true)
        guard confirmation.runModal() == .alertFirstButtonReturn else { return }
        guard !coordinator.isBusy, coordinator.detectedTopology == topology else {
            alert(title: String(localized: "The display setup changed"),
                  message: String(localized: "Reopen the menu and check the detected profile before saving."))
            return
        }
        coordinator.saveCurrent(external: topology.hasExternalDisplays, expectedTopology: topology)
    }
    @objc private func restore() {
        guard !coordinator.isBusy else { return }
        coordinator.restoreNow()
    }
    @objc private func toggleAutomatic() {
        let enabled = !coordinator.automaticEnabled
        UserDefaults.standard.set(enabled, forKey: automaticKey)
        coordinator.setAutomatic(enabled)
    }

    @objc private func toggleLogin() {
        guard !coordinator.isBusy else { return }
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            alert(title: String(localized: "Couldn’t change Open at Login"), message: error.localizedDescription)
        }
        updateMenuItems()
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
           NSWorkspace.shared.open(url) { return }
        alert(title: String(localized: "Allow Accessibility"),
              message: String(localized: "In System Settings, go to Privacy & Security → Accessibility and turn on MacTop."))
    }

    @objc private func openProfiles() {
        guard !coordinator.isBusy else { return }
        let directory = ProfileStore.defaultDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            NSWorkspace.shared.open(directory)
        } catch { alert(title: String(localized: "Could not open the profiles folder"), message: error.localizedDescription) }
    }

    @objc private func about() {
        guard !coordinator.isBusy else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? String(localized: "development build")
        alert(title: String(localized: "MacTop \(version) · Local beta"), message: String(localized: """
            Restore your open windows to their saved desktops.

            Save a profile for each display setup you use. Opening or closing the lid can change the detected setup. Try Restore Now before enabling automatic restoration.

            Only saving a layout replaces a profile. Your apps and documents stay open. Profiles are stored locally.

            Uses SpacePigeon 2.2.2 and other MIT-licensed components. See Contents/Resources/ThirdParty for notices. The target test system is macOS 26.6.2.
            """))
    }

    private func makeAlert(title: String, message: String) -> NSAlert {
        let alert = NSAlert()
        if let icon = MacTopIcon.applicationImage { alert.icon = icon }
        alert.messageText = title
        alert.informativeText = message
        return alert
    }

    private func alert(title: String, message: String) {
        guard !coordinator.isBusy else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = makeAlert(title: title, message: message)
        let accept = alert.addButton(withTitle: String(localized: "OK"))
        let panel = alert.window
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.window === panel, event.keyCode == 53 else { return event }
            accept.performClick(nil)
            return nil
        }
        defer { if let escape { NSEvent.removeMonitor(escape) } }
        alert.runModal()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        prepareForTermination { sender.reply(toApplicationShouldTerminate: true) }
    }

    func prepareForTermination(reply: @escaping () -> Void) -> NSApplication.TerminateReply {
        notice.dismiss()
        overlay.hide()
        coordinator.stop()
        guard coordinator.isBusy else { return .terminateNow }
        Task {
            await coordinator.waitUntilIdle()
            reply()
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        notice.dismiss()
        overlay.hide()
        coordinator.stop()
        for (center, observer) in observers { center.removeObserver(observer) }
    }
}
