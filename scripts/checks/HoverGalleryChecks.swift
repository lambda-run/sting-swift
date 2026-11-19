import AppKit
import StingRender
import OneShotUICatalogSupport

@MainActor enum HoverGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller, width: 920, height: 780)
        }
        func hit(_ id: String) -> HitRegion {
            guard let hit = frame().hits.first(where: { $0.value == id }) else {
                preconditionFailure("Missing hover target: \(id)")
            }
            return hit
        }
        func showTooltipExamples() {
            controller.scroll(-100_000)
            controller.scroll(UILibrary.navigationScrollTarget(44, width: 920, height: 780))
            _ = frame()
        }
        func text(_ value: String) -> Bool {
            frame().commands.contains {
                if case .centerText(_, let text, _, _, _) = $0 { return text == value }
                return false
            }
        }
        func event(_ type: NSEvent.EventType, _ rect: Rect) -> NSEvent {
            NSEvent.mouseEvent(
                with: type,
                location: controller.surface.convert(
                    NSPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: controller.window!.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        func hover(_ id: String) {
            controller.surface.mouseMoved(with: event(.mouseMoved, hit(id).rect))
            _ = frame()
        }
        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<150 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Native hover condition timed out")
        }
        func key(_ code: UInt16) {
            let key = NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber,
                characters: code == 48 ? "\t" : (code == 53 ? "\u{1b}" : " "))
            controller.surface.keyDown(with: key)
        }
        controller.showWindow(nil)
        try await wait {
            controller.window?.isVisible == true && controller.window?.alphaValue == 1
        }
        showTooltipExamples()
        hover("hint.bold")
        try await Task.sleep(for: .milliseconds(100))
        precondition(!text("Bold ⌘B"))
        try await wait { text("Bold ⌘B") }
        controller.surface.draw()
        let controls = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        precondition(
            controls.contains {
                $0.accessibilityLabel() == "Bold ⌘B" && $0.accessibilityHelp() == "Bold ⌘B"
            })
        key(53)
        try await wait { !text("Bold ⌘B") }
        try await Task.sleep(for: .milliseconds(450))
        precondition(!text("Bold ⌘B") && controller.window?.isVisible == true)
        controller.surface.mouseExited(with: event(.mouseMoved, Rect(0, 0, 1, 1)))
        controller.handle(hit("hint.italic"))
        try await wait { text("Italic") }
        controller.surface.mouseExited(with: event(.mouseMoved, Rect(0, 0, 1, 1)))
        hover("profile.trigger")
        try await wait { frame().hits.contains { $0.value == "profile.message" } }
        controller.surface.mouseExited(with: event(.mouseMoved, Rect(0, 0, 1, 1)))
        _ = frame()
        try await Task.sleep(for: .milliseconds(70))
        hover("profile.message")
        precondition(
            frame().hits.contains { $0.value == "profile.message" },
            "Crossing the gap must preserve the preview")
        controller.surface.draw()
        let profileAX = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        precondition(
            profileAX.contains {
                $0.accessibilityRole() == .staticText
                    && $0.accessibilityLabel()?.contains("Alex Lee. Online") == true
            })
        controller.handle(hit("profile.trigger"))
        controller.surface.mouseExited(with: event(.mouseMoved, Rect(0, 0, 1, 1)))
        _ = frame()
        try await Task.sleep(for: .milliseconds(400))
        precondition(frame().hits.contains { $0.value == "profile.message" })
        let link = hit("hint.link")
        controller.surface.mouseDown(with: event(.leftMouseDown, link.rect))
        try await wait { !frame().hits.contains { $0.value == "profile.message" } }
        controller.handle(hit("profile.trigger"))
        _ = frame()
        try await wait { frame().hits.contains { $0.value == "profile.message" } }
        key(48)
        key(49)
        try await wait { !frame().hits.contains { $0.value == "profile.message" } }
        precondition(
            frame().commands.contains {
                if case .text(_, let value, _, _, _) = $0 {
                    return value == "Message example opened."
                }
                return false
            })
        hover("hint.bold")
        controller.scroll(-100_000)
        try await Task.sleep(for: .milliseconds(500))
        precondition(!text("Bold ⌘B") && !frame().hits.contains { $0.value == "profile.message" })
        showTooltipExamples()
        hover("hint.bold")
        controller.close()
        try await Task.sleep(for: .milliseconds(500))
        precondition(controller.window?.isVisible != true)
        print(
            "Native hover checks passed: tooltip delay/focus/help/Escape, profile gap crossing/static text/pin/outside dismissal/message, offscreen cancellation and owner close."
        )
    }
}
