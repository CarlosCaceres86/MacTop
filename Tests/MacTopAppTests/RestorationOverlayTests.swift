import AppKit
import XCTest
@testable import MacTopApp

final class RestorationOverlayTests: XCTestCase {
    func testOverlayCoversDisplaysWithoutTakingFocusAndClosesWhenFinished() async throws {
        try await MainActor.run {
            guard !NSScreen.screens.isEmpty else { throw XCTSkip("No graphical session is available") }
            _ = NSApplication.shared
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let keyWindow = NSApplication.shared.keyWindow
            let overlay = RestorationOverlayController()
            defer { overlay.hide() }

            overlay.update(phase: .recoveringDesktops, profileName: "MacBook + monitor")
            let panels = overlay.panels
            XCTAssertEqual(panels.count, NSScreen.screens.count)
            XCTAssertTrue(panels.allSatisfy { $0.contentView === $0.veil && !$0.veil.illustration.isHidden })
            for panel in panels {
                XCTAssertFalse(panel.canBecomeKey)
                XCTAssertFalse(panel.canBecomeMain)
                XCTAssertFalse(panel.isKeyWindow)
                XCTAssertFalse(panel.isMainWindow)
                XCTAssertTrue(panel.isVisible)
                XCTAssertTrue(panel.isOpaque)
                XCTAssertTrue(panel.ignoresMouseEvents)
                XCTAssertEqual(panel.level, .floating)
                XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
                XCTAssertTrue(panel.styleMask.contains(.borderless))
                XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
                XCTAssertTrue(panel.collectionBehavior.contains(.stationary))
                XCTAssertTrue(panel.collectionBehavior.contains(.ignoresCycle))
                XCTAssertFalse(panel.collectionBehavior.contains(.fullScreenPrimary))
                XCTAssertTrue(NSScreen.screens.contains { $0.frame == panel.frame })
            }
            XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, frontmost)
            XCTAssertTrue(NSApplication.shared.keyWindow === keyWindow)

            overlay.update(phase: .placingWindows, profileName: "MacBook + monitor")
            XCTAssertTrue(zip(panels, overlay.panels).allSatisfy { $0 === $1 })
            overlay.update(phase: .verifying, profileName: "MacBook + monitor")
            overlay.update(phase: nil, profileName: "MacBook + monitor")
            XCTAssertTrue(overlay.panels.isEmpty)
            XCTAssertTrue(panels.allSatisfy { !$0.isVisible })
        }
    }

    func testDestinationPositionsAndStableActivityDoNotRestartAnimation() async throws {
        try await MainActor.run {
            guard !NSScreen.screens.isEmpty else { throw XCTSkip("No graphical session is available") }
            let overlay = RestorationOverlayController()
            defer { overlay.hide() }
            let move = RestorationActivity.move(sourceBuiltIn: true, targetBuiltIn: false, sameDisplay: false,
                                                display: "External", position: 2, count: 3)
            overlay.update(phase: .recoveringDesktops, profileName: "Desk", activity: move)
            let illustration = try XCTUnwrap(overlay.panels.first?.veil.illustration)
            XCTAssertEqual(illustration.displayedPositions, [1, 2, 3])
            XCTAssertEqual(illustration.highlightedPosition, 2)
            let renderCount = illustration.renderCount
            overlay.update(phase: .recoveringDesktops, profileName: "Desk", activity: move)
            overlay.update(phase: .recoveringDesktops, profileName: "Renamed desk", activity: move)
            overlay.update(phase: .verifying, profileName: "Desk", activity: move)
            XCTAssertEqual(illustration.renderCount, renderCount)

            overlay.update(phase: .recoveringDesktops, profileName: "Desk", activity:
                .move(sourceBuiltIn: false, targetBuiltIn: false, sameDisplay: true,
                      display: "External", position: 9, count: 12))
            XCTAssertEqual(illustration.displayedPositions, [7, 8, 9, 10, 11])
            XCTAssertEqual(illustration.highlightedPosition, 9)
            XCTAssertEqual(illustration.renderCount, renderCount + 1)
        }
    }

    func testInterimVerificationKeepsWindowActivityAndAccessibleDescription() async {
        await MainActor.run {
            let view = RestorationOverlayView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
            let activity = RestorationActivity.windows(builtIn: false, display: "External")
            view.update(phase: .placingWindows, profileName: "Desk", activity: activity)
            let renderCount = view.illustration.renderCount
            view.update(phase: .verifying, profileName: "Desk", activity: activity)
            XCTAssertEqual(view.accessibilityLabel(), "\(String(localized: "Placing windows")). External")
            XCTAssertEqual(view.illustration.renderCount, renderCount)
            view.update(phase: .verifying, profileName: "Desk", activity: .verify)
            XCTAssertEqual(view.accessibilityLabel(), "\(String(localized: "Verifying layout")). Desk")
            XCTAssertEqual(view.illustration.renderCount, renderCount + 1)
        }
    }

    func testMotionPreferenceStopsAnimationsAndAllActivityKindsRender() async {
        await MainActor.run {
            let view = RestorationOverlayIllustrationView(frame: NSRect(x: 0, y: 0, width: 244, height: 112))
            func animationCount(_ layer: CALayer) -> Int {
                (layer.animationKeys()?.count ?? 0) + (layer.sublayers ?? []).reduce(0) { $0 + animationCount($1) }
            }
            let move = RestorationActivity.move(sourceBuiltIn: false, targetBuiltIn: true, sameDisplay: false,
                                                display: "MacBook", position: 1, count: 3)
            view.update(phase: .recoveringDesktops, activity: move, reduceMotion: false)
            XCTAssertGreaterThan(animationCount(view.layer!), 0)
            view.update(phase: .recoveringDesktops, activity: move, reduceMotion: true)
            XCTAssertEqual(animationCount(view.layer!), 0)
            XCTAssertEqual(view.highlightedPosition, 1)

            for activity in [RestorationActivity.create(builtIn: false, display: "External"),
                             .windows(builtIn: true, display: "MacBook"), .verify] {
                view.update(phase: .recoveringDesktops, activity: activity, reduceMotion: true)
                XCTAssertEqual(animationCount(view.layer!), 0)
                XCTAssertNil(view.highlightedPosition)
                XCTAssertTrue(view.displayedPositions.isEmpty)
            }
            view.update(phase: .recoveringDesktops, activity:
                .move(sourceBuiltIn: false, targetBuiltIn: false, sameDisplay: false,
                      display: "Second external", position: 0, count: 0), reduceMotion: true)
            XCTAssertEqual(view.displayedPositions, [1])
            XCTAssertEqual(view.highlightedPosition, 1)
        }
    }

    func testClosingForScreenChangeReplacesEveryPanelOnNextRestoration() async throws {
        try await MainActor.run {
            guard !NSScreen.screens.isEmpty else { throw XCTSkip("No graphical session is available") }
            let overlay = RestorationOverlayController()
            defer { overlay.hide() }
            overlay.update(phase: .placingWindows, profileName: "MacBook")
            let oldPanels = overlay.panels
            overlay.hide()
            XCTAssertTrue(overlay.panels.isEmpty)
            XCTAssertTrue(oldPanels.allSatisfy { !$0.isVisible })
            overlay.update(phase: .recoveringDesktops, profileName: "MacBook + monitor")
            XCTAssertEqual(overlay.panels.count, NSScreen.screens.count)
            XCTAssertTrue(overlay.panels.allSatisfy { panel in !oldPanels.contains { $0 === panel } })
            XCTAssertTrue(oldPanels.allSatisfy { !$0.isVisible })
            XCTAssertTrue(overlay.panels.allSatisfy { panel in NSScreen.screens.contains { $0.frame == panel.frame } })
        }
    }
}
