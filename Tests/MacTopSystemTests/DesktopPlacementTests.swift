import ApplicationServices
import MacTopCore
import XCTest

@testable import MacTopSystem

final class DesktopPlacementTests: XCTestCase {
  private let uuid = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

  @MainActor
  func testCrossDisplayArrivalAtWrongIndexGetsOneVerifiedLocalCorrection() async throws {
    let before = state(builtIn: [1, 2], external: [3])
    var observed = before
    var steps: [OrdinaryDesktopReturnStep] = []
    var closes = 0
    let result = try await DesktopPlacementExecution.execute(
      step: step, expected: before, snapshot: { observed }, open: { true }, close: { closes += 1 },
      activate: { _, _, _ in XCTFail("An inactive desktop requires no switch") },
      drag: { next, _ in
        steps.append(next)
        observed = steps.count == 1
          ? self.state(builtIn: [1], external: [3, 2]) : self.state(builtIn: [1], external: [2, 3])
      }, pause: {}, attempts: 1)
    XCTAssertEqual(result.displays.last?.spaces.map(\.id), [2, 3])
    XCTAssertEqual(steps.map(\.sourceDisplayID), ["built-in", "external"])
    XCTAssertEqual(steps.map(\.spaceID), [2, 2])
    XCTAssertEqual(closes, 1)
  }

  @MainActor
  func testIntermediateArrivalIndexCanSettleWithoutACorrectiveDrag() async throws {
    let before = state(builtIn: [1, 2], external: [3])
    let intermediate = state(builtIn: [1], external: [3, 2])
    let final = state(builtIn: [1], external: [2, 3])
    var observed = before
    var drags = 0
    var pauses = 0
    let result = try await DesktopPlacementExecution.execute(
      step: step, expected: before, snapshot: { observed }, open: { true }, close: {},
      activate: { _, _, _ in XCTFail("No activation needed") },
      drag: { _, _ in drags += 1; observed = intermediate },
      pause: { pauses += 1; observed = final }, attempts: 2)
    XCTAssertEqual(result, final)
    XCTAssertEqual(drags, 1)
    XCTAssertEqual(pauses, 1)
  }

  @MainActor
  func testNoEffectDoesNotRetryDrag() async {
    let before = state(builtIn: [1, 2], external: [3])
    var drags = 0
    do {
      _ = try await DesktopPlacementExecution.execute(
        step: step, expected: before, snapshot: { before }, open: { false }, close: {},
        activate: { _, _, _ in }, drag: { _, _ in drags += 1 }, pause: {}, attempts: 2)
      XCTFail("No observed relocation must fail")
    } catch {}
    XCTAssertEqual(drags, 1)
  }

  @MainActor
  func testDelayedArrivalAfterReleasePollsUnchangedSnapshotWithoutRepeatingDrag() async throws {
    let before = state(builtIn: [1, 2], external: [3])
    let after = state(builtIn: [1], external: [2, 3])
    var drags = 0
    var observations = 0
    var pauses = 0
    let result = try await DesktopPlacementExecution.execute(
      step: step, expected: before, snapshot: {
        guard drags > 0 else { return before }
        observations += 1
        return observations == 1 ? before : after
      }, open: { true }, close: {}, activate: { _, _, _ in },
      drag: { _, _ in drags += 1 }, pause: { pauses += 1 }, attempts: 2)
    XCTAssertEqual(result, after)
    XCTAssertEqual(drags, 1)
    XCTAssertEqual(observations, 2)
    XCTAssertEqual(pauses, 1)
  }

  @MainActor
  func testRetriesSourceThumbnailPreparationOnce() async {
    let before = state(builtIn: [1, 2], external: [3])
    let after = state(builtIn: [1], external: [2, 3])
    for recovers in [true, false] {
      var observed = before
      var preparations = 0
      var opens = 0
      var closes = 0
      var reads = 0
      do {
        let result = try await DesktopPlacementExecution.execute(
          step: step, expected: before, snapshot: { reads += 1; return observed },
          open: { opens += 1; return true }, close: { closes += 1 },
          activate: { _, _, _ in XCTFail("The active desktop should stay in place") },
          drag: { _, _ in
            preparations += 1
            if preparations == 1 || !recovers { throw SystemFailure.sourceThumbnailUnstable }
            observed = after
          }, pause: {}, attempts: 1)
        XCTAssertTrue(recovers)
        XCTAssertEqual(result, after)
      } catch SystemFailure.sourceThumbnailUnstable {
        XCTAssertFalse(recovers, "A transient failure should recover without a manual retry")
      } catch {
        XCTFail("Unexpected error: \(error)")
      }
      XCTAssertEqual(preparations, 2)
      XCTAssertEqual(opens, 1)
      XCTAssertEqual(closes, 1)
      XCTAssertEqual(reads, recovers ? 4 : 3, "A second preparation failure must skip post-drag observation")
    }
  }

  @MainActor
  func testTransientReadAfterDragRetriesOnlyObservation() async throws {
    let before = state(builtIn: [1, 2], external: [3])
    let after = state(builtIn: [1], external: [2, 3])
    var drags = 0
    var observations = 0
    var pauses = 0
    let result = try await DesktopPlacementExecution.execute(
      step: step, expected: before, snapshot: {
        guard drags > 0 else { return before }
        observations += 1
        if observations == 1 { throw SystemFailure.snapshotReadTransient("Inventory unavailable") }
        return after
      }, open: { true }, close: {}, activate: { _, _, _ in },
      drag: { _, _ in drags += 1; throw SystemFailure.partial("Drag reply failed") },
      pause: { pauses += 1 }, attempts: 2)
    XCTAssertEqual(result, after)
    XCTAssertEqual(drags, 1)
    XCTAssertEqual(observations, 2)
    XCTAssertEqual(pauses, 1)
  }

  @MainActor
  func testTransientReadAfterActivationRetriesOnlyObservationAndPassesFreshContext() async throws {
    let before = state(builtIn: [1, 2], external: [3], current: 2)
    let inactive = state(builtIn: [1, 2], external: [3])
    let after = state(builtIn: [1], external: [2, 3])
    var switches = 0
    var observations = 0
    var drags = 0
    var resumes = 0
    _ = try await DesktopPlacementExecution.execute(
      step: step, expected: before, snapshot: {
        if drags > 0 { return after }
        guard switches > 0 else { return before }
        observations += 1
        if observations == 1 { throw SystemFailure.snapshotReadTransient("Inventory unavailable") }
        return inactive
      }, open: { true }, close: {}, activate: { _, _, _ in switches += 1 },
      drag: { _, _ in drags += 1 },
      resumeAfterActivation: { request, reference in
        resumes += 1
        XCTAssertEqual(request, self.step)
        XCTAssertEqual(reference, inactive)
      }, pause: {}, attempts: 2)
    XCTAssertEqual(switches, 1)
    XCTAssertEqual(observations, 2)
    XCTAssertEqual(resumes, 1)
    XCTAssertEqual(drags, 1)
  }

  @MainActor
  func testTransientReadBudgetAfterDragStopsWithoutRepeatingGesture() async {
    let before = state(builtIn: [1, 2], external: [3])
    var drags = 0
    var observations = 0
    do {
      _ = try await DesktopPlacementExecution.execute(
        step: step, expected: before, snapshot: {
          guard drags > 0 else { return before }
          observations += 1
          throw SystemFailure.snapshotReadTransient("Inventory unavailable")
        }, open: { true }, close: {}, activate: { _, _, _ in },
        drag: { _, _ in drags += 1 }, pause: {}, attempts: 2)
      XCTFail("An unreadable result cannot certify a move")
    } catch SystemFailure.partial {} catch { XCTFail("Unexpected error: \(error)") }
    XCTAssertEqual(drags, 1)
    XCTAssertEqual(observations, 2)
  }

  @MainActor
  func testFatalReadAfterDragStopsImmediately() async {
    let before = state(builtIn: [1, 2], external: [3])
    var drags = 0
    var observations = 0
    do {
      _ = try await DesktopPlacementExecution.execute(
        step: step, expected: before, snapshot: {
          guard drags > 0 else { return before }
          observations += 1
          throw SystemFailure.unavailable("Helper is missing")
        }, open: { true }, close: {}, activate: { _, _, _ in },
        drag: { _, _ in drags += 1 }, pause: { XCTFail("A fatal read must not retry") }, attempts: 3)
      XCTFail("Missing helper must stop observation")
    } catch SystemFailure.unavailable {} catch { XCTFail("Unexpected error: \(error)") }
    XCTAssertEqual(observations, 1)
    XCTAssertEqual(drags, 1)
  }

  @MainActor
  func testTransientReadBeforeDragStopsBeforeGesture() async {
    var drags = 0
    var opens = 0
    do {
      _ = try await DesktopPlacementExecution.execute(
        step: step, expected: state(builtIn: [1, 2], external: [3]),
        snapshot: { throw SystemFailure.snapshotReadTransient("Inventory unavailable") },
        open: { opens += 1; return true }, close: {}, activate: { _, _, _ in },
        drag: { _, _ in drags += 1 }, pause: {}, attempts: 3)
      XCTFail("Readback retries apply only after an issued gesture")
    } catch SystemFailure.snapshotReadTransient {} catch { XCTFail("Unexpected error: \(error)") }
    XCTAssertEqual(drags, 0)
    XCTAssertEqual(opens, 0)
  }

  @MainActor
  func testInconsistentSnapshotReadIsTypedAsTransient() async {
    var reads = 0
    do {
      _ = try await MacWindowSystem.readSnapshot(
        scope: .displays,
        managedDisplays: {
          reads += 1
          return [ManagedDisplay(display: "built-in", current: UInt64(reads), spaces: [])]
        }, physicalDisplays: { _ in [] }, hasPermission: { true }, inventory: { _ in ([], true) })
      XCTFail("An inconsistent bracket must not return a snapshot")
    } catch SystemFailure.snapshotReadTransient {} catch { XCTFail("Unexpected error: \(error)") }
    XCTAssertEqual(reads, 6)
  }

  @MainActor
  func testInventoryAcquisitionExitIsTransientAndOtherExitsAreFatal() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let helper = directory.appendingPathComponent("spacectl")
    for status in [1, 2, 3] {
      try Data("#!/bin/sh\nexit \(status)\n".utf8).write(to: helper)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
      do {
        _ = try await MacWindowSystem(helperURL: helper).displaySnapshot()
        XCTFail("A failed helper must not produce a snapshot")
      } catch SystemFailure.snapshotReadTransient {
        XCTAssertEqual(status, 1)
      } catch SystemFailure.unavailable {
        XCTAssertNotEqual(status, 1)
      } catch { XCTFail("Unexpected error: \(error)") }
    }
    try Data("#!/bin/sh\nprintf '{'\n".utf8).write(to: helper)
    do {
      _ = try await MacWindowSystem(helperURL: helper).displaySnapshot()
      XCTFail("Malformed output must not produce a snapshot")
    } catch is DecodingError {} catch { XCTFail("Malformed output must remain fatal: \(error)") }
  }

  @MainActor
  func testChangedActiveDesktopPreventsThumbnailRetry() async {
    let before = state(builtIn: [1, 2], external: [3])
    var observed = before
    var preparations = 0
    do {
      _ = try await DesktopPlacementExecution.execute(
        step: step, expected: before, snapshot: { observed }, open: { true }, close: {},
        activate: { _, _, _ in XCTFail("A user desktop change should be respected") },
        drag: { _, _ in
          preparations += 1
          observed = self.state(builtIn: [1, 2], external: [3], current: 2)
          throw SystemFailure.sourceThumbnailUnstable
        }, pause: {}, attempts: 1)
      XCTFail("The active desktop changed before the retry")
    } catch SystemFailure.changed {} catch {
      XCTFail("Expected a changed desktop error, got \(error)")
    }
    XCTAssertEqual(preparations, 1)
  }

  @MainActor
  func testUnrelatedDeltaStopsBeforeCorrection() async {
    let before = state(builtIn: [1, 2], external: [3])
    var observed = before
    var drags = 0
    var observations = 0
    do {
      _ = try await DesktopPlacementExecution.execute(
        step: step, expected: before, snapshot: {
          if drags > 0 {
            observations += 1
            if observations == 1 { throw SystemFailure.snapshotReadTransient("Inventory unavailable") }
          }
          return observed
        }, open: { true }, close: {},
        activate: { _, _, _ in },
        drag: { _, _ in drags += 1; observed = self.state(builtIn: [1, 9], external: [3, 2]) },
        pause: {}, attempts: 3)
      XCTFail("An extra desktop is not a certified arrival")
    } catch {}
    XCTAssertEqual(drags, 1)
    XCTAssertEqual(observations, 2)
  }

  @MainActor
  func testCancellationAfterDragObservesAndNeverCorrects() async {
    let before = state(builtIn: [1, 2], external: [3])
    var observed = before
    var reads = 0
    var drags = 0
    var transientReads = 0
    let operation = Task { @MainActor in
      try await DesktopPlacementExecution.execute(
        step: step, expected: before, snapshot: {
          reads += 1
          if drags > 0 && transientReads == 0 {
            transientReads += 1
            throw SystemFailure.snapshotReadTransient("Inventory unavailable")
          }
          return observed
        },
        open: { true }, close: {}, activate: { _, _, _ in },
        drag: { _, _ in
          drags += 1
          observed = self.state(builtIn: [1], external: [3, 2])
          withUnsafeCurrentTask { $0?.cancel() }
        }, pause: {}, attempts: 2)
    }
    do { _ = try await operation.value; XCTFail("Cancelled operation must stop") }
    catch { XCTAssertTrue(error is CancellationError) }
    XCTAssertEqual(drags, 1)
    XCTAssertEqual(reads, 4)
  }

  @MainActor
  func testActiveSourceSwitchesToExistingSiblingAndReopensWithoutOwningUserMC() async throws {
    let before = state(builtIn: [1, 2], external: [3], current: 2)
    var observed = before
    var opens = 0
    var closes = 0
    var switches: [UInt64] = []
    _ = try await DesktopPlacementExecution.execute(
      step: step, expected: before, snapshot: { observed },
      open: { opens += 1; return opens > 1 }, close: { closes += 1 },
      activate: { id, display, _ in
        XCTAssertEqual(display, "built-in")
        switches.append(id)
        observed = self.state(builtIn: [1, 2], external: [3], current: id)
      },
      drag: { _, _ in observed = self.state(builtIn: [1], external: [2, 3]) },
      pause: {}, attempts: 1)
    XCTAssertEqual(switches, [1])
    XCTAssertEqual(opens, 2)
    XCTAssertEqual(closes, 0)
  }

  @MainActor
  func testCorrectionAlsoDeactivatesMovedSpaceIfMacOSActivatedItOnArrival() async throws {
    let before = state(builtIn: [1, 2], external: [3])
    var observed = before
    var drags = 0
    var switches: [UInt64] = []
    _ = try await DesktopPlacementExecution.execute(
      step: step, expected: before, snapshot: { observed }, open: { true }, close: {},
      activate: { id, display, _ in
        XCTAssertEqual(display, "external")
        switches.append(id)
        observed = self.state(builtIn: [1], external: [3, 2], externalCurrent: id)
      },
      drag: { _, _ in
        drags += 1
        observed = drags == 1 ? self.state(builtIn: [1], external: [3, 2], externalCurrent: 2)
          : self.state(builtIn: [1], external: [2, 3])
      }, pause: {}, attempts: 1)
    XCTAssertEqual(drags, 2)
    XCTAssertEqual(switches, [3])
  }

  @MainActor
  func testPointerReleasesOnCancellationAndRestoresOurCursor() async {
    var location = CGPoint(x: 5, y: 8)
    var events: [CGEventType] = []
    let pointer = MissionControlPointer(
      location: { location }, leftButtonDown: { false },
      post: { type, point in events.append(type); location = point })
    let operation = Task { @MainActor in
      defer { pointer.restore() }
      try pointer.send(.mouseMoved, to: CGPoint(x: 100, y: 100))
      try pointer.send(.leftMouseDown, to: CGPoint(x: 100, y: 100))
      try pointer.send(.leftMouseDragged, to: CGPoint(x: 200, y: 100))
      withUnsafeCurrentTask { $0?.cancel() }
      try Task.checkCancellation()
    }
    do { _ = try await operation.value; XCTFail("Expected cancellation") } catch {}
    XCTAssertEqual(events, [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved])
    XCTAssertEqual(location, CGPoint(x: 5, y: 8))
  }

  @MainActor
  func testPointerDoesNotReplaceTheUsersNewCursorPosition() throws {
    var location = CGPoint.zero
    var events: [CGEventType] = []
    let pointer = MissionControlPointer(location: { location }, leftButtonDown: { false },
      post: { type, point in events.append(type); location = point })
    try pointer.send(.mouseMoved, to: CGPoint(x: 100, y: 100))
    location = CGPoint(x: 400, y: 400)
    pointer.restore()
    XCTAssertEqual(location, CGPoint(x: 400, y: 400))
    XCTAssertEqual(events, [.mouseMoved])
  }

  @MainActor
  func testPointerDoesNotInterruptAnExistingPhysicalDrag() {
    var posts = 0
    let pointer = MissionControlPointer(location: { .zero }, leftButtonDown: { true }, post: { _, _ in posts += 1 })
    XCTAssertThrowsError(try pointer.send(.mouseMoved, to: CGPoint(x: 100, y: 100)))
    pointer.restore()
    XCTAssertEqual(posts, 0)
  }

  func testHelperDecodesStableUUIDAndCurrentSpace() throws {
    let data = Data("[{\"display\":\"external\",\"current\":2,\"spaces\":[{\"id\":2,\"type\":0,\"uuid\":\"11111111-2222-3333-4444-555555555555\"}]}]".utf8)
    let result = try JSONDecoder().decode([ManagedDisplay].self, from: data)
    XCTAssertEqual(result[0].current, 2)
    XCTAssertEqual(result[0].spaces[0].uuid, uuid)
  }

  func testTileGeometryUsesHostAnchorAndExactInsertionOrdinal() throws {
    let raw = CGRect(x: 200, y: 100, width: 80, height: 60)
    XCTAssertEqual(MissionControlTileGeometry.visibleFrame(raw, centered: true), CGRect(x: 160, y: 70, width: 80, height: 60))
    XCTAssertEqual(MissionControlTileGeometry.visibleFrame(raw, centered: false), raw)
    XCTAssertEqual(try MissionControlTileGeometry.destinationAnchor(sourceIndex: 1, targetIndex: 0, sourceCount: 3, targetCount: 1, sameDisplay: false), .init(index: 0, before: true))
    XCTAssertEqual(try MissionControlTileGeometry.destinationAnchor(sourceIndex: 0, targetIndex: 2, sourceCount: 3, targetCount: 3, sameDisplay: true), .init(index: 2, before: false))
    XCTAssertThrowsError(try MissionControlTileGeometry.destinationAnchor(sourceIndex: 0, targetIndex: 3, sourceCount: 3, targetCount: 3, sameDisplay: true))
  }

  private var step: OrdinaryDesktopReturnStep {
    .init(spaceID: 2, stableUUID: uuid, sourceDisplayID: "built-in", targetDisplayID: "external", targetIndex: 0, slot: 0)
  }

  private func state(builtIn: [UInt64], external: [UInt64], current: UInt64 = 1, externalCurrent: UInt64 = 3) -> DesktopSnapshot {
    func spaces(_ ids: [UInt64]) -> [SpaceSnapshot] {
      ids.map { .init(id: $0, kind: .ordinary, stableUUID: $0 == 2 ? uuid : nil) }
    }
    return DesktopSnapshot(displays: [
      .init(id: "built-in", isBuiltIn: true, frame: .init(x: 0, y: 0, width: 1440, height: 900),
        spaces: spaces(builtIn), currentSpaceID: current),
      .init(id: "external", isBuiltIn: false, frame: .init(x: -1920, y: 0, width: 1920, height: 1080),
        spaces: spaces(external), currentSpaceID: externalCurrent),
    ], windows: [])
  }
}
