import AppKit

/// Mechanical event/polling support only; each scenario owns its assertions.
@MainActor enum NativeCheckSupport {
    static func key(
        _ code: UInt16, windowNumber: Int, characters: String = "",
        ignoringModifiers: String = "", modifiers: NSEvent.ModifierFlags = [],
        timestamp: TimeInterval = 0, type: NSEvent.EventType = .keyDown
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: modifiers, timestamp: timestamp,
            windowNumber: windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: ignoringModifiers, isARepeat: false, keyCode: code)!
    }

    static func wait(
        _ condition: () -> Bool, failure: @autoclosure () -> Error
    ) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw failure()
    }
}
