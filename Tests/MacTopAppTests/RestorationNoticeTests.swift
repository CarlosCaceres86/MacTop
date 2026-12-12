import AppKit
import XCTest
@testable import MacTopApp

final class RestorationNoticeTests: XCTestCase {
    func testNoticeDoesNotTakeFocusAndRetryRunsOnlyOnce() async throws {
        try await MainActor.run {
            guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw XCTSkip("No graphical session is available") }
            _ = NSApplication.shared
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let keyWindow = NSApp.keyWindow
            let notice = RestorationNotice()
            defer { notice.dismiss() }
            var retries = 0
            notice.show { retries += 1 }
            let panel = try XCTUnwrap(notice.panel)

            XCTAssertTrue(panel.isVisible)
            XCTAssertFalse(panel.canBecomeKey)
            XCTAssertFalse(panel.canBecomeMain)
            XCTAssertFalse(panel.isKeyWindow)
            XCTAssertFalse(panel.ignoresMouseEvents)
            XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
            XCTAssertEqual(panel.level, .floating)
            XCTAssertTrue(screen.visibleFrame.contains(panel.frame))
            XCTAssertEqual(panel.frame.maxX, screen.visibleFrame.maxX - 16, accuracy: 1)
            XCTAssertEqual(panel.frame.maxY, screen.visibleFrame.maxY - 16, accuracy: 1)
            XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, frontmost)
            XCTAssertTrue(NSApp.keyWindow === keyWindow)

            panel.retryButton.performClick(nil)
            panel.retryButton.performClick(nil)
            XCTAssertEqual(retries, 1)
            XCTAssertNil(notice.panel)
            XCTAssertNil(notice.expirationTimer)
            XCTAssertFalse(panel.isVisible)
        }
    }

    func testReplacedDismissedAndExpiredNoticesCannotRetry() async throws {
        try await MainActor.run {
            guard !NSScreen.screens.isEmpty else { throw XCTSkip("No graphical session is available") }
            _ = NSApplication.shared
            let notice = RestorationNotice()
            defer { notice.dismiss() }
            var oldRetries = 0
            var newRetries = 0
            notice.show { oldRetries += 1 }
            let oldPanel = try XCTUnwrap(notice.panel)
            let oldTimer = try XCTUnwrap(notice.expirationTimer)
            notice.show { newRetries += 1 }
            let newPanel = try XCTUnwrap(notice.panel)
            oldPanel.retryButton.performClick(nil)
            oldTimer.fire()
            XCTAssertTrue(notice.panel === newPanel)
            XCTAssertFalse(oldPanel.isVisible)
            XCTAssertEqual(oldRetries, 0)
            newPanel.dismissButton.performClick(nil)
            newPanel.retryButton.performClick(nil)
            XCTAssertNil(notice.panel)
            XCTAssertEqual(newRetries, 0)

            notice.show { newRetries += 1 }
            let expiringPanel = try XCTUnwrap(notice.panel)
            let timer = try XCTUnwrap(notice.expirationTimer)
            XCTAssertEqual(timer.fireDate.timeIntervalSinceNow, 10, accuracy: 0.5)
            timer.fire()
            expiringPanel.retryButton.performClick(nil)
            XCTAssertNil(notice.panel)
            XCTAssertNil(notice.expirationTimer)
            XCTAssertFalse(expiringPanel.isVisible)
            XCTAssertEqual(newRetries, 0)
        }
    }

    func testDismissalAndExpirationReleaseRetryCapture() async throws {
        try await MainActor.run {
            guard !NSScreen.screens.isEmpty else { throw XCTSkip("No graphical session is available") }
            _ = NSApplication.shared
            let notice = RestorationNotice()
            defer { notice.dismiss() }
            for expires in [false, true] {
                var capture: NSObject? = NSObject()
                weak let weakCapture = capture
                notice.show { [capture] in _ = capture }
                capture = nil
                XCTAssertNotNil(weakCapture)
                if expires { notice.expirationTimer?.fire() }
                else { notice.dismiss() }
                XCTAssertNil(weakCapture)
            }
        }
    }
}
