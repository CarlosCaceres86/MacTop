import AppKit
import ApplicationServices
import MacTopCore
import OSLog

struct MissionControlDisplayGroup {
  let displayID: UInt32?
  let frame: CGRect?
}

struct MissionControlDesktopBar {
  let list: AXUIElement
  let buttons: [AXUIElement]

  func matches(_ display: DisplaySnapshot) -> Bool {
    !display.spaces.isEmpty && display.spaces.allSatisfy { $0.kind == .ordinary }
      && buttons.count == display.spaces.count
  }
}

// Every physical display must be associated, even when the requested display has an exact AXDisplayID.
func missionControlDisplayIndices(
  groups: [MissionControlDisplayGroup], displays: [UInt32: CGRect]
) throws -> [UInt32: Int] {
  guard groups.count == displays.count else { throw missionControlUnavailable() }
  var associated: [UInt32: Int] = [:]
  for (index, group) in groups.enumerated() {
    let id: UInt32
    if let explicit = group.displayID {
      guard displays[explicit] != nil else { throw missionControlUnavailable() }
      id = explicit
    } else {
      guard let frame = group.frame else { throw missionControlUnavailable() }
      let matching = displays.filter { _, actual in
        abs(frame.minX - actual.minX) < 0.5 && abs(frame.minY - actual.minY) < 0.5
          && abs(frame.width - actual.width) < 0.5 && abs(frame.height - actual.height) < 0.5
      }.map(\.key)
      guard matching.count == 1, let match = matching.first else { throw missionControlUnavailable() }
      id = match
    }
    guard associated[id] == nil else { throw missionControlUnavailable() }
    associated[id] = index
  }
  return associated
}

func missionControlDisplayIndex(
  target: UInt32, groups: [MissionControlDisplayGroup], displays: [UInt32: CGRect]
) throws -> Int {
  guard let index = try missionControlDisplayIndices(groups: groups, displays: displays)[target] else {
    throw missionControlUnavailable()
  }
  return index
}

enum MissionControlReadinessRequirement: Equatable {
  case create(displayID: String)
  case move(OrdinaryDesktopReturnStep)
}

enum MissionControlReadinessIssue: String, Equatable {
  case missingDisplayGroups, ambiguousDisplayGroups, physicalDisplays
  case sourceBar, targetBar, sourceThumbnails, targetThumbnails, targetAddControl

  var message: String {
    switch self {
    case .missingDisplayGroups:
      String(localized: "Mission Control is not ready: display groups are missing. Check that every display appears, then retry.")
    case .ambiguousDisplayGroups:
      String(localized: "Mission Control is not ready: display groups cannot be uniquely associated. Check the display arrangement, then retry.")
    case .physicalDisplays:
      String(localized: "Mission Control is not ready: the physical display layout changed. Check the connected displays, then retry.")
    case .sourceBar:
      String(localized: "Mission Control is not ready: the source desktop bar is missing or ambiguous. Reopen Mission Control, then retry.")
    case .targetBar:
      String(localized: "Mission Control is not ready: the destination desktop bar is missing or ambiguous. Reopen Mission Control, then retry.")
    case .sourceThumbnails:
      String(localized: "Mission Control is not ready: source desktop thumbnails are incomplete. Wait for them to appear, then retry.")
    case .targetThumbnails:
      String(localized: "Mission Control is not ready: destination desktop thumbnails are incomplete. Wait for them to appear, then retry.")
    case .targetAddControl:
      String(localized: "Mission Control is not ready: the destination “+” control is missing or ambiguous. Reopen Mission Control, then retry.")
    }
  }
}

struct MissionControlReadinessControls {
  var barIsValid = false
  var thumbnailsAreValid = false
  var addControlIsValid = false
}

func missionControlControlIssue(
  requirement: MissionControlReadinessRequirement,
  controls: (String) -> MissionControlReadinessControls
) -> MissionControlReadinessIssue? {
  switch requirement {
  case .create(let displayID):
    return controls(displayID).addControlIsValid ? nil : .targetAddControl
  case .move(let step):
    let source = controls(step.sourceDisplayID)
    guard source.barIsValid else { return .sourceBar }
    guard source.thumbnailsAreValid else { return .sourceThumbnails }
    if step.sourceDisplayID == step.targetDisplayID { return nil }
    let target = controls(step.targetDisplayID)
    guard target.barIsValid else { return .targetBar }
    return target.thumbnailsAreValid ? nil : .targetThumbnails
  }
}

func missionControlUnavailable() -> SystemFailure {
  .unavailable(String(localized: "Could not uniquely identify the display or Mission Control controls."))
}

@MainActor
final class MissionControlAccessibility {
  private static let logger = Logger(subsystem: "local.mactop.MacTop", category: "Restoration")

  private static func readinessFailure(_ issue: MissionControlReadinessIssue) -> SystemFailure {
    logger.error("Mission Control readiness failed: \(issue.rawValue, privacy: .public)")
    return .unavailable(issue.message)
  }

  nonisolated static func hostBundleIDs(majorVersion: Int) -> [String] {
    majorVersion >= 27 ? ["com.apple.WindowManager", "com.apple.dock"]
      : ["com.apple.dock", "com.apple.WindowManager"]
  }

  // Readback and cleanup must finish after an issued action, including on task cancellation.
  static func pause() async {
    await Task.detached { try? await Task.sleep(nanoseconds: 100_000_000) }.value
  }

  func open(
    expected: DesktopSnapshot, requirement: MissionControlReadinessRequirement,
    extendWhile: (() -> Bool)? = nil
  ) async throws -> Bool {
    guard AXIsProcessTrusted() else { throw MacTopCoreError.missingPermission }
    var issue: MissionControlReadinessIssue = .missingDisplayGroups
    func ready() -> Bool {
      guard let current = readinessIssue(expected: expected, requirement: requirement) else { return true }
      issue = current
      return false
    }
    if isPresent {
      for _ in 0..<30 {
        try Task.checkCancellation()
        if ready() { return false }
        await Self.pause()
      }
      throw Self.readinessFailure(issue)
    }
    try Task.checkCancellation()
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      NSWorkspace.shared.openApplication(
        at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration: configuration
      ) { _, error in
        if let error { continuation.resume(throwing: error) }
        else { continuation.resume() }
      }
    }
    if await Self.waitForOwnedOpening(
      isReady: ready,
      isPresent: { self.isPresent }, extendWhile: extendWhile
    ) { return true }
    // Opening may have completed late; close only the UI that this call requested.
    try? await close()
    try Task.checkCancellation()
    throw Self.readinessFailure(issue)
  }

  static func waitForOwnedOpening(
    isReady: () -> Bool, isPresent: () -> Bool, extendWhile: (() -> Bool)?,
    pause: (Duration) async -> Void = { try? await Task.sleep(for: $0) },
    now: () -> ContinuousClock.Instant = { .now }
  ) async -> Bool {
    let pollInterval = Duration.milliseconds(100)
    for _ in 0..<30 {
      guard !Task.isCancelled else { return false }
      if isReady() { return true }
      await pause(pollInterval)
    }

    guard let extendWhile else { return false }
    let deadline = now().advanced(by: .seconds(2))
    while !Task.isCancelled, now() < deadline, extendWhile() {
      if isReady() { return now() < deadline }
      guard isPresent() else { break }
      let remaining = now().duration(to: deadline)
      guard remaining > .zero else { break }
      await pause(min(pollInterval, remaining))
    }
    return false
  }

  func requireOpen(expected: DesktopSnapshot, requirement: MissionControlReadinessRequirement) async throws {
    var issue: MissionControlReadinessIssue = .missingDisplayGroups
    for _ in 0..<30 {
      guard isPresent else {
        throw SystemFailure.changed(String(localized: "Mission Control closed during recovery. It will not be reopened."))
      }
      guard let current = readinessIssue(expected: expected, requirement: requirement) else { return }
      issue = current
      try Task.checkCancellation()
      await Self.pause()
    }
    throw Self.readinessFailure(issue)
  }

  func close() async throws {
    guard isPresent else { return }
    let source = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
      CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap)
    }
    for _ in 0..<20 {
      if !isPresent { return }
      await Self.pause()
    }
    throw SystemFailure.partial(String(localized: "Could not verify that Mission Control closed."))
  }

  func pressAdd(displayID: String, expected: DesktopSnapshot) throws {
    guard AXIsProcessTrusted() else { throw MacTopCoreError.missingPermission }
    guard let root = root() else { throw missionControlUnavailable() }
    let physical = try physicalDisplays(expected: expected)
    guard let target = physical.first(where: { $0.uuid.caseInsensitiveCompare(displayID) == .orderedSame }) else {
      throw missionControlUnavailable()
    }
    let groups = Self.children(root).filter { Self.identifier($0) == "mc.display" }
    let descriptions = groups.map { group in
      MissionControlDisplayGroup(
        displayID: (Self.attribute(group, "AXDisplayID") as? NSNumber)?.uint32Value,
        frame: Self.frame(group))
    }
    let index = try missionControlDisplayIndex(
      target: target.id, groups: descriptions,
      displays: Dictionary(uniqueKeysWithValues: physical.map { ($0.id, $0.frame) }))
    let buttons = Self.find(groups[index], identifier: "mc.spaces.add", depth: 4)
    guard buttons.count == 1, let button = buttons.first,
      Self.attribute(button, kAXRoleAttribute) as? String == kAXButtonRole else {
      throw missionControlUnavailable()
    }
    try Task.checkCancellation()
    let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
    guard status == .success else {
      throw SystemFailure.partial(String(localized: "Mission Control returned an error when clicking “+” (\(status.rawValue)). The result will be checked without repeating the click."))
    }
  }

  func locatedRoot() -> (element: AXUIElement, centeredTiles: Bool)? {
    for bundle in Self.hostBundleIDs(majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
      guard let application = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { continue }
      let host = AXUIElementCreateApplication(application.processIdentifier)
      AXUIElementSetMessagingTimeout(host, 0.15)
      let roots = bundle == "com.apple.dock"
        ? Self.children(host).filter { Self.identifier($0) == "mc" } : [host]
      if let ready = roots.first(where: { Self.children($0).contains { Self.identifier($0) == "mc.display" } }) {
        return (ready, bundle == "com.apple.WindowManager")
      }
    }
    return nil
  }

  private func root() -> AXUIElement? { locatedRoot()?.element }

  private var isPresent: Bool {
    if root() != nil { return true }
    guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return false }
    let application = AXUIElementCreateApplication(dock.processIdentifier)
    AXUIElementSetMessagingTimeout(application, 0.15)
    return Self.children(application).contains { Self.identifier($0) == "mc" }
  }

  private func readinessIssue(
    expected: DesktopSnapshot, requirement: MissionControlReadinessRequirement
  ) -> MissionControlReadinessIssue? {
    guard let root = root() else { return .missingDisplayGroups }
    let groups = Self.children(root).filter { Self.identifier($0) == "mc.display" }
    // Avoid display inventory and AX subtree work until all groups have arrived.
    guard groups.count >= expected.displays.count else { return .missingDisplayGroups }
    guard groups.count == expected.displays.count else { return .ambiguousDisplayGroups }
    guard let physical = try? physicalDisplays(expected: expected) else { return .physicalDisplays }
    guard let indices = try? missionControlDisplayIndices(
      groups: groups.map { .init(displayID: (Self.attribute($0, "AXDisplayID") as? NSNumber)?.uint32Value, frame: Self.frame($0)) },
      displays: Dictionary(uniqueKeysWithValues: physical.map { ($0.id, $0.frame) })) else {
      return .ambiguousDisplayGroups
    }
    return missionControlControlIssue(requirement: requirement) { displayID in
      guard let display = expected.displays.first(where: { $0.id == displayID }),
        let actual = physical.first(where: { $0.uuid.caseInsensitiveCompare(displayID) == .orderedSame }),
        let index = indices[actual.id] else { return .init() }
      let group = groups[index]
      if case .create = requirement {
        let adds = Self.find(group, identifier: "mc.spaces.add", depth: 4)
        return .init(addControlIsValid: adds.count == 1 && Self.attribute(adds[0], kAXRoleAttribute) as? String == kAXButtonRole)
      }
      guard let bar = Self.desktopBar(in: group) else { return .init() }
      return .init(barIsValid: true, thumbnailsAreValid: bar.matches(display))
    }
  }

  static func desktopBar(in group: AXUIElement) -> MissionControlDesktopBar? {
    let lists = find(group, identifier: "mc.spaces.list", depth: 4)
    guard lists.count == 1, let list = lists.first else { return nil }
    let buttons = children(list).filter { attribute($0, kAXRoleAttribute) as? String == kAXButtonRole }
    return .init(list: list, buttons: buttons)
  }

  func physicalDisplays(expected: DesktopSnapshot) throws -> [(id: UInt32, uuid: String, frame: CGRect)] {
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(0, nil, &count) == .success, count == expected.displays.count,
      count <= 1 || NSScreen.screensHaveSeparateSpaces else { throw missionControlUnavailable() }
    var ids = [UInt32](repeating: 0, count: Int(count))
    guard CGGetActiveDisplayList(count, &ids, &count) == .success, Int(count) == ids.count else {
      throw missionControlUnavailable()
    }
    return try ids.map { id in
      guard CGDisplayIsInMirrorSet(id) == 0, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else {
        throw missionControlUnavailable()
      }
      let token = CFUUIDCreateString(nil, uuid)! as String
      let matches = expected.displays.filter { $0.id.caseInsensitiveCompare(token) == .orderedSame }
      guard matches.count == 1, matches[0].frame.rect == CGDisplayBounds(id),
        matches[0].isBuiltIn == (CGDisplayIsBuiltin(id) != 0) else { throw missionControlUnavailable() }
      return (id, token, CGDisplayBounds(id))
    }
  }

  static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
  }

  static func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
  }

  static func identifier(_ element: AXUIElement) -> String {
    attribute(element, kAXIdentifierAttribute) as? String ?? ""
  }

  static func find(_ element: AXUIElement, identifier: String, depth: Int) -> [AXUIElement] {
    if Self.identifier(element) == identifier { return [element] }
    guard depth > 0 else { return [] }
    return children(element).flatMap { find($0, identifier: identifier, depth: depth - 1) }
  }

  static func frame(_ element: AXUIElement) -> CGRect? {
    guard let position = attribute(element, kAXPositionAttribute), let size = attribute(element, kAXSizeAttribute),
      CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    let pointValue = position as! AXValue
    let sizeValue = size as! AXValue
    var point = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(pointValue, .cgPoint, &point), AXValueGetValue(sizeValue, .cgSize, &dimensions),
      point.x.isFinite, point.y.isFinite, dimensions.width > 0, dimensions.height > 0,
      dimensions.width.isFinite, dimensions.height.isFinite else { return nil }
    return CGRect(origin: point, size: dimensions)
  }
}
