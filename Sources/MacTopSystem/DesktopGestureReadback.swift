import MacTopCore

enum DesktopGestureReadback {
  @MainActor
  static func acquire(_ snapshot: () async throws -> DesktopSnapshot) async throws -> DesktopSnapshot? {
    do { return try await snapshot() }
    catch SystemFailure.snapshotReadTransient { return nil }
  }
}
