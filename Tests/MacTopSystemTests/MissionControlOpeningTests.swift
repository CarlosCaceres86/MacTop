import XCTest

@testable import MacTopSystem

@MainActor
final class MissionControlOpeningTests: XCTestCase {
  func testReadyOpeningDoesNotWait() async {
    let opening = Opening()
    opening.readyAt = .zero

    let ready = await opening.wait()

    XCTAssertTrue(ready)
    XCTAssertEqual(opening.elapsed, .zero)
    XCTAssertEqual(opening.displayChecks, 0)
  }

  func testDisplayGroupsCanArriveDuringExtraWait() async {
    let opening = Opening()
    opening.readyAt = .milliseconds(3400)

    let ready = await opening.wait()

    XCTAssertTrue(ready)
    XCTAssertEqual(opening.elapsed, .milliseconds(3400))
    XCTAssertGreaterThan(opening.displayChecks, 0)
  }

  func testExtraWaitExhaustsAfterTwoSeconds() async {
    let opening = Opening()

    let ready = await opening.wait()

    XCTAssertFalse(ready)
    XCTAssertEqual(opening.elapsed, .seconds(5))
  }

  func testOtherOpeningsKeepTheOriginalWait() async {
    let opening = Opening()
    opening.readyAt = .milliseconds(3400)

    let ready = await opening.wait(allowExtraWait: false)

    XCTAssertFalse(ready)
    XCTAssertEqual(opening.elapsed, .seconds(3))
    XCTAssertEqual(opening.displayChecks, 0)
  }

  func testExtraWaitStopsWhenMissionControlClosesOrDisplaysChange() async {
    for closesMissionControl in [false, true] {
      let opening = Opening()
      if closesMissionControl {
        opening.closedAt = .milliseconds(3200)
      } else {
        opening.displaysChangedAt = .milliseconds(3200)
      }

      let ready = await opening.wait()

      XCTAssertFalse(ready)
      XCTAssertEqual(opening.elapsed, .milliseconds(3200))
    }
  }

  func testCancellationStopsExtraWait() async {
    let opening = Opening()
    opening.cancelAt = .milliseconds(3200)
    let task = Task { await opening.wait() }

    let ready = await task.value

    XCTAssertFalse(ready)
    XCTAssertEqual(opening.elapsed, .milliseconds(3200))
  }
}

@MainActor
private final class Opening {
  private let start = ContinuousClock.now
  var elapsed: Duration = .zero
  var readyAt: Duration?
  var closedAt: Duration?
  var displaysChangedAt: Duration?
  var cancelAt: Duration?
  var displayChecks = 0

  func wait(allowExtraWait: Bool = true) async -> Bool {
    await MissionControlAccessibility.waitForOwnedOpening(
      isReady: { self.readyAt.map { self.elapsed >= $0 } ?? false },
      isPresent: { self.closedAt.map { self.elapsed < $0 } ?? true },
      extendWhile: allowExtraWait ? {
        self.displayChecks += 1
        return self.displaysChangedAt.map { self.elapsed < $0 } ?? true
      } : nil,
      pause: { duration in
        self.elapsed += duration
        if self.cancelAt == self.elapsed { withUnsafeCurrentTask { $0?.cancel() } }
      },
      now: { self.start.advanced(by: self.elapsed) })
  }
}
