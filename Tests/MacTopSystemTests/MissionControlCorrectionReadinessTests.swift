import MacTopCore
import XCTest

@testable import MacTopSystem

@MainActor
final class MissionControlCorrectionReadinessTests: XCTestCase {
  func testStandaloneInactiveCorrectionWaitsForFreshReadinessWithoutReopening() async throws {
    let before = state()
    let intermediate = state(source: [1], target: [3, 2])
    let after = state(source: [1], target: [2, 3])
    var observed = before
    var opens = 0
    var drags = 0
    var checks = 0
    var controlsReady = false
    let result = try await DesktopPlacementExecution.execute(
      step: step, expected: before, snapshot: { observed },
      open: { opens += 1; return true }, close: {},
      activate: { _, _, _ in XCTFail("The retained sibling is already active") },
      drag: { _, _ in
        drags += 1
        if drags == 2 { XCTAssertTrue(controlsReady) }
        observed = drags == 1 ? intermediate : after
      }, requireOpen: { request, reference in
        checks += 1
        XCTAssertEqual(request, self.correction)
        XCTAssertEqual(reference, intermediate)
        XCTAssertEqual(drags, 1)
        await Task.yield()
        controlsReady = true
      }, pause: {}, attempts: 1)
    XCTAssertEqual(result, after)
    XCTAssertEqual(opens, 1)
    XCTAssertEqual(drags, 2)
    XCTAssertEqual(checks, 1)
  }

  func testStandaloneClosedCorrectionDoesNotReopenOrDragAgain() async throws {
    let before = state()
    let intermediate = state(source: [1], target: [3, 2])
    var observed = before
    var opens = 0
    var drags = 0
    do {
      _ = try await DesktopPlacementExecution.execute(
        step: step, expected: before, snapshot: { observed },
        open: { opens += 1; return true }, close: {},
        activate: { _, _, _ in XCTFail("The retained sibling is already active") },
        drag: { _, _ in drags += 1; observed = intermediate },
        requireOpen: { request, reference in
          XCTAssertEqual(request, self.correction)
          XCTAssertEqual(reference, intermediate)
          throw SystemFailure.changed("Mission Control closed")
        }, pause: {}, attempts: 1)
      XCTFail("A manually closed Mission Control must stop correction")
    } catch SystemFailure.changed {} catch { XCTFail("Unexpected error: \(error)") }
    XCTAssertEqual(opens, 1)
    XCTAssertEqual(drags, 1)
  }

  func testStandaloneActivatedCorrectionReopensWithCurrentContextAndNoDuplicateCheck() async throws {
    let before = state()
    let activatedArrival = state(source: [1], target: [3, 2], targetActive: 2)
    let inactiveArrival = state(source: [1], target: [3, 2])
    let after = state(source: [1], target: [2, 3])
    var observed = before
    var opens = 0
    var reopens = 0
    var drags = 0
    var closes = 0
    let result = try await DesktopPlacementExecution.execute(
      step: step, expected: before, snapshot: { observed },
      open: { opens += 1; return false }, close: { closes += 1 },
      activate: { spaceID, displayID, _ in
        XCTAssertEqual(spaceID, 3)
        XCTAssertEqual(displayID, "target")
        observed = inactiveArrival
      }, drag: { _, _ in
        drags += 1
        observed = drags == 1 ? activatedArrival : after
      }, resumeAfterActivation: { request, reference in
        reopens += 1
        XCTAssertEqual(request, self.correction)
        XCTAssertEqual(reference, inactiveArrival)
      }, requireOpen: { _, _ in XCTFail("Activation reopening already checks readiness") },
      pause: {}, attempts: 1)
    XCTAssertEqual(result, after)
    XCTAssertEqual(opens, 1)
    XCTAssertEqual(reopens, 1)
    XCTAssertEqual(drags, 2)
    XCTAssertEqual(closes, 0)
  }

  private var step: OrdinaryDesktopReturnStep {
    .init(spaceID: 2, stableUUID: nil, sourceDisplayID: "source",
      targetDisplayID: "target", targetIndex: 0, slot: 0)
  }

  private var correction: OrdinaryDesktopReturnStep {
    .init(spaceID: 2, stableUUID: nil, sourceDisplayID: "target",
      targetDisplayID: "target", targetIndex: 0, slot: 0)
  }

  private func state(source: [UInt64] = [1, 2], target: [UInt64] = [3], targetActive: UInt64 = 3) -> DesktopSnapshot {
    .init(displays: [
      .init(id: "source", isBuiltIn: true, frame: .init(x: 0, y: 0, width: 1440, height: 900),
        spaces: source.map { .init(id: $0, kind: .ordinary) }, currentSpaceID: 1),
      .init(id: "target", isBuiltIn: false, frame: .init(x: -1920, y: 0, width: 1920, height: 1080),
        spaces: target.map { .init(id: $0, kind: .ordinary) }, currentSpaceID: targetActive),
    ], windows: [])
  }
}
