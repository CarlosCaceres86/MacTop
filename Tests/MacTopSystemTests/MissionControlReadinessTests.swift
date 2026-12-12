import ApplicationServices
import MacTopCore
import XCTest

@testable import MacTopSystem

final class MissionControlReadinessTests: XCTestCase {
  private let frames: [UInt32: CGRect] = [
    10: CGRect(x: 0, y: 0, width: 1440, height: 900),
    20: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
    30: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
  ]

  func testExactSourceAndTargetIDsDoNotBypassMissingThirdDisplay() {
    let groups = [
      MissionControlDisplayGroup(displayID: 10, frame: frames[10]),
      MissionControlDisplayGroup(displayID: 20, frame: frames[20]),
    ]
    XCTAssertThrowsError(try missionControlDisplayIndex(target: 10, groups: groups, displays: frames))
    XCTAssertThrowsError(try missionControlDisplayIndex(target: 20, groups: groups, displays: frames))
  }

  func testExactSourceAndTargetIDsDoNotBypassAmbiguousThirdDisplay() {
    let groups = [
      MissionControlDisplayGroup(displayID: 10, frame: frames[10]),
      MissionControlDisplayGroup(displayID: 20, frame: frames[20]),
      MissionControlDisplayGroup(displayID: 20, frame: frames[30]),
    ]
    XCTAssertThrowsError(try missionControlDisplayIndices(groups: groups, displays: frames))
  }

  func testEveryDisplayCanBeAssociatedUsingMixedExactIDsAndGeometry() throws {
    let groups = [
      MissionControlDisplayGroup(displayID: nil, frame: frames[30]),
      MissionControlDisplayGroup(displayID: 10, frame: nil),
      MissionControlDisplayGroup(displayID: nil, frame: frames[20]),
    ]
    XCTAssertEqual(try missionControlDisplayIndices(groups: groups, displays: frames), [10: 1, 20: 2, 30: 0])
  }

  func testMovingRequiresBothBarsAndThumbnailsWithoutAnyAddControls() {
    var inspected: [String] = []
    let issue = missionControlControlIssue(requirement: .move(step())) { display in
      inspected.append(display)
      return .init(barIsValid: true, thumbnailsAreValid: true, addControlIsValid: false)
    }
    XCTAssertNil(issue)
    XCTAssertEqual(inspected, ["source", "target"])
  }

  func testThumbnailInventoryMatchDoesNotRequirePublishedGeometry() {
    let placeholder = AXUIElementCreateApplication(-1)
    let bar = MissionControlDesktopBar(list: placeholder, buttons: [placeholder, placeholder])
    let display = DisplaySnapshot(id: "source", isBuiltIn: true,
      frame: .init(x: 0, y: 0, width: 1440, height: 900),
      spaces: [1, 2].map { .init(id: $0, kind: .ordinary) }, currentSpaceID: 1)
    XCTAssertTrue(bar.matches(display))
    XCTAssertFalse(MissionControlDesktopBar(list: placeholder, buttons: [placeholder]).matches(display))
  }

  func testMovingReportsTheIncompleteControlPhase() {
    let valid = MissionControlReadinessControls(barIsValid: true, thumbnailsAreValid: true)
    for (display, controls, expected) in [
      ("source", MissionControlReadinessControls(), MissionControlReadinessIssue.sourceBar),
      ("source", MissionControlReadinessControls(barIsValid: true), .sourceThumbnails),
      ("target", MissionControlReadinessControls(), .targetBar),
      ("target", MissionControlReadinessControls(barIsValid: true), .targetThumbnails),
    ] {
      XCTAssertEqual(missionControlControlIssue(requirement: .move(step())) {
        $0 == display ? controls : valid
      }, expected)
    }
  }

  func testSameDisplayMoveReusesCompleteBarAndThumbnails() {
    var inspections = 0
    let issue = missionControlControlIssue(requirement: .move(step(target: "source"))) { _ in
      inspections += 1
      return .init(barIsValid: true, thumbnailsAreValid: inspections == 1)
    }
    XCTAssertEqual(inspections, 1)
    XCTAssertNil(issue)
    XCTAssertEqual(missionControlControlIssue(requirement: .move(step(target: "source"))) { _ in
      .init(barIsValid: true)
    }, .sourceThumbnails)
  }

  func testCreationRequiresOnlyTheTargetAddControl() {
    var inspected: [String] = []
    XCTAssertNil(missionControlControlIssue(requirement: .create(displayID: "target")) {
      inspected.append($0)
      return .init(addControlIsValid: true)
    })
    XCTAssertEqual(inspected, ["target"])
    XCTAssertEqual(missionControlControlIssue(requirement: .create(displayID: "target")) { _ in
      .init(barIsValid: true, thumbnailsAreValid: true)
    }, .targetAddControl)
  }

  private func step(target: String = "target") -> OrdinaryDesktopReturnStep {
    .init(spaceID: 2, stableUUID: nil, sourceDisplayID: "source",
      targetDisplayID: target, targetIndex: 0, slot: 0)
  }
}
