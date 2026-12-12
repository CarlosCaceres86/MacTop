import AppKit
import OSLog

/// A visual cover only: it neither activates MacTop nor participates in restoration.
@MainActor
final class RestorationOverlayController {
    private static let log = Logger(subsystem: "local.mactop.MacTop", category: "Restoration")
    private var visibleSince: TimeInterval?
    private(set) var panels: [RestorationOverlayPanel] = []
    private var phase: LayoutCoordinator.RestorationPhase?
    private var profileName = ""
    private var activity: RestorationActivity?

    func update(phase: LayoutCoordinator.RestorationPhase?, profileName: String, activity: RestorationActivity? = nil) {
        self.phase = phase
        self.profileName = profileName
        self.activity = activity
        guard let phase else { hide(); return }
        if panels.isEmpty {
            rebuildPanels()
            if !panels.isEmpty { visibleSince = ProcessInfo.processInfo.systemUptime }
        }
        for panel in panels { panel.update(phase: phase, profileName: profileName, activity: activity) }
    }

    func hide() {
        phase = nil
        for panel in panels { panel.close() }
        panels.removeAll()
        if let visibleSince {
            let milliseconds = Int((ProcessInfo.processInfo.systemUptime - visibleSince) * 1000)
            Self.log.notice("Veil visible for \(milliseconds, privacy: .public) ms")
            self.visibleSince = nil
        }
    }

    private func rebuildPanels() {
        guard let phase else { return }
        let screens = NSScreen.screens
        panels = screens.map { screen in
            let panel = RestorationOverlayPanel(screen: screen)
            panel.update(phase: phase, profileName: profileName, activity: activity)
            panel.orderFrontRegardless()
            return panel
        }
    }
}

@MainActor
final class RestorationOverlayPanel: NSPanel {
    let veil: RestorationOverlayView

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen) {
        veil = RestorationOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .floating
        collectionBehavior = [.stationary, .canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
        ignoresMouseEvents = true
        isOpaque = true
        backgroundColor = NSColor(srgbRed: 0.059, green: 0.114, blue: 0.161, alpha: 1)
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = String(localized: "Restoring layout · MacTop")
        contentView = veil
    }

    func update(phase: LayoutCoordinator.RestorationPhase, profileName: String, activity: RestorationActivity? = nil) {
        veil.update(phase: phase, profileName: profileName, activity: activity)
    }
}
