import CoreGraphics

enum PointerActivity {
    static func isBusy() -> Bool {
        let state = CGEventSourceStateID.hidSystemState
        let buttons: [CGMouseButton] = [.left, .right, .center]
        if buttons.contains(where: { CGEventSource.buttonState(state, button: $0) }) { return true }
        let events: [CGEventType] = [.mouseMoved, .scrollWheel, .leftMouseDragged, .rightMouseDragged,
                                     .otherMouseDragged, .leftMouseUp, .rightMouseUp, .otherMouseUp]
        return events.contains { CGEventSource.secondsSinceLastEventType(state, eventType: $0) < 0.35 }
    }
}
