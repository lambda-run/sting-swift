@preconcurrency import ApplicationServices
import Foundation
import StingRender

enum DictationTypingPermissions {
    static var status: DictationTypingAccess {
        let accessibilityGranted = AXIsProcessTrusted()
        return DictationTypingAccess(
            accessibilityGranted: accessibilityGranted,
            eventPostingGranted: accessibilityGranted && CGPreflightPostEventAccess())
    }

    static func request(_ status: DictationTypingAccess) {
        switch status {
        case .accessibilityRequired:
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        case .eventPostingBlocked:
            _ = CGRequestPostEventAccess()
        case .ready:
            break
        }
    }
}
