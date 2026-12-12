import StingAppKit
import AppKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor enum AgentGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller)
        }
        func jump(_ index: Int, relative: Double = 0) {
            GalleryCheckSupport.jump(
                controller, card: index, width: controller.surface.bounds.width, relative: relative, frame: frame)
        }
        func hit(_ id: String) -> HitRegion {
            guard let value = frame().hits.first(where: { $0.value == id || $0.keyboardID == id })
            else { preconditionFailure("Missing agent target: \(id)") }
            return value
        }
        func key(_ code: UInt16) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber)
        }
        func focusSlider(_ id: String) {
            let rect = hit(id).rect,
                point = controller.surface.convert(
                    NSPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1)!
                if type == .leftMouseDown {
                    controller.surface.mouseDown(with: event)
                } else {
                    controller.surface.mouseUp(with: event)
                }
            }
        }
        func wait(line: Int = #line, _ condition: () -> Bool) async throws {
            let end = ProcessInfo.processInfo.systemUptime + 4
            while ProcessInfo.processInfo.systemUptime < end {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            preconditionFailure("Native agent wait expired at line \(line)")
        }
        controller.showWindow(nil)
        try await wait { controller.window?.alphaValue == 1 }
        let production = DesktopAppearance.shared.value
        let sibling = try UILibraryWindow(initialWidth: 920, initialHeight: 780)
        defer { sibling.close() }
        let siblingAppearance = sibling.playgroundAppearanceValue
        let theme = hit("library.theme")
        precondition(theme.accessibility.role == .popup)
        let themeElement = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        .first { $0.accessibilityLabel() == theme.accessibility.label }
        precondition(themeElement?.accessibilityRole() == .popUpButton)
        controller.handle(theme)
        let panel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        precondition(hit("library.theme").accessibility.expanded == true)
        precondition(panel.frame.maxY < controller.window!.frame.maxY)
        panel.keyDown(with: key(119))
        panel.keyDown(with: key(126))
        panel.keyDown(with: key(36))
        precondition(!panel.isVisible && controller.playgroundAppearanceValue.theme == .paper)
        precondition(hit("library.theme").accessibility.expanded == false)
        controller.handle(hit("library.theme"))
        let materialPanel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        materialPanel.keyDown(with: key(119))
        materialPanel.keyDown(with: key(36))
        precondition(
            controller.playgroundAppearanceValue.glass
                && controller.playgroundAppearanceValue.theme == .paper)
        controller.handle(hit("library.theme"))
        let resetMaterial = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        resetMaterial.keyDown(with: key(119))
        resetMaterial.keyDown(with: key(36))
        precondition(!controller.playgroundAppearanceValue.glass)
        for theme in [ColorTheme.light, .sting, .paper] {
            controller.setPlaygroundTheme(theme)
            _ = frame()
            precondition(
                controller.playgroundAppearanceValue.theme == theme
                    && controller.surface.localAppearance?.theme == theme)
            precondition(controller.window?.appearance?.name == (theme.isLight ? .aqua : .darkAqua))
            precondition(
                sibling.playgroundAppearanceValue == siblingAppearance
                    && DesktopAppearance.shared.value == production,
                "Playground themes must stay local to their window")
            precondition(hit("library.theme").accessibility.label?.contains(theme.title) == true)
        }

        jump(88)
        controller.handle(hit("agent.transit.pause"))
        controller.handle(hit("agent.transit.reset"))
        focusSlider("slider:agent.transit.speed")
        controller.surface.keyDown(with: key(119))
        precondition(hit("slider:agent.transit.speed").slider?.value == 3)
        focusSlider("slider:agent.transit.capacity")
        controller.surface.keyDown(with: key(115))
        precondition(hit("slider:agent.transit.capacity").slider?.value == 1)
        controller.handle(hit("agent.transit.hitl"))
        precondition(hit("agent.transit.hitl").accessibility.checked == false)
        controller.handle(hit("agent.transit.hitl"))
        precondition(hit("agent.transit.hitl").accessibility.checked == true)
        controller.handle(hit("agent.transit.fire.intake"))
        let step = hit("agent.transit.step")
        for _ in 0..<120 {
            if frame().hits.contains(where: { $0.value.hasPrefix("agent.transit.approve.") }) {
                break
            }
            controller.handle(step)
        }
        let approve = frame().hits.first { $0.value.hasPrefix("agent.transit.approve.") }
        precondition(approve != nil, "Paused Step must reach an approval")
        controller.handle(approve!)
        precondition(
            !frame().hits.contains { $0.value == approve!.value }, "Approval must be consumed once")
        jump(88, relative: 336)
        controller.handle(hit("agent.transit"))
        controller.surface.keyDown(with: key(115))
        precondition(hit("agent.transit").accessibility.label?.contains("visits") == true)
        controller.surface.keyDown(with: key(53))
        precondition(hit("agent.transit").accessibility.label?.contains("agent tokens") == true)

        jump(89)
        controller.handle(hit("trace.waterfall.reset"))
        controller.handle(hit("trace.waterfall.speed.4"))
        precondition(hit("trace.waterfall.speed.4").accessibility.checked == true)
        controller.surface.keyDown(with: key(115))
        precondition(hit("trace.waterfall.speed.0.5").accessibility.checked == true)
        controller.surface.keyDown(with: key(119))
        precondition(hit("trace.waterfall.speed.4").accessibility.checked == true)
        jump(89, relative: 156)
        controller.handle(hit("trace.waterfall.rows"))
        controller.surface.keyDown(with: key(115))
        precondition(
            hit("trace.waterfall.rows").accessibility.label?.contains("Orchestrator") == true)
        controller.surface.keyDown(with: key(125))
        precondition(
            hit("trace.waterfall.rows").accessibility.label?.contains("Plan the launch") == true)
        controller.surface.keyDown(with: key(53))
        jump(89)
        controller.handle(hit("trace.waterfall.failure"))
        precondition(
            frame().commands.contains {
                if case .text(_, let value, _, _, _) = $0 { return value == "Show success" }
                if case .centerText(_, let value, _, _, _) = $0 { return value == "Show success" }
                return false
            })
        controller.handle(hit("trace.waterfall.reset"))
        controller.handle(hit("trace.waterfall.rows"))
        controller.surface.keyDown(with: key(119))
        precondition(
            hit("trace.waterfall.rows").accessibility.label?.contains("Write pricing page") == true)
        precondition(
            hit("trace.waterfall.row.wp").rect.y + hit("trace.waterfall.row.wp").rect.height
                <= controller.surface.bounds.height)
        controller.surface.keyDown(with: key(115))
        precondition(hit("trace.waterfall.row.orc").rect.y >= UILibrary.contentTop - 8)

        jump(90)
        controller.handle(hit("subscription.reset"))
        controller.handle(hit("subscription.event.signup"))
        try await wait { frame().hits.contains { $0.value == "subscription.event.add card" } }
        controller.handle(hit("subscription.event.add card"))
        try await wait { frame().hits.contains { $0.value == "subscription.event.payment fails" } }
        controller.handle(hit("subscription.event.payment fails"))
        try await wait { frame().hits.contains { $0.value == "subscription.event.pause" } }
        controller.handle(hit("subscription.event.pause"))
        try await wait { frame().hits.contains { $0.value == "subscription.event.resume" } }
        controller.handle(hit("subscription.event.resume"))
        try await wait {
            hit("subscription").accessibility.label?.contains("Current state: Past due") == true
        }
        controller.handle(hit("subscription.auto"))
        precondition(hit("subscription.auto").accessibility.checked == true)
        controller.handle(hit("subscription.auto"))
        precondition(hit("subscription.auto").accessibility.checked == false)
        controller.handle(hit("subscription.reset"))

        controller.window?.setContentSize(NSSize(width: 390, height: 780))
        try await wait { controller.surface.bounds.width == 390 }
        jump(88, relative: 420)
        precondition(
            frame().hits.filter { $0.value == "agent.transit" && $0.accessibility.role == .group }
                .count == 1)
        let map = hit("agent.transit").rect
        precondition(
            controller.surface.horizontalScrollAction?(100, CGPoint(x: map.x + 20, y: map.y + 20))
                == true)
        jump(89, relative: 156)
        precondition(hit("trace.waterfall.rows").accessibility.role == .group)
        let trace = hit("trace.waterfall.row.orc").rect
        precondition(
            controller.surface.horizontalScrollAction?(
                100, CGPoint(x: trace.x + 20, y: trace.y + 20)) == true)
        precondition(hit("trace.waterfall.row.orc").rect == trace)
        jump(90, relative: 116)
        let diagram = hit("subscription").rect
        precondition(
            controller.surface.horizontalScrollAction?(
                100, CGPoint(x: diagram.x + 20, y: diagram.y + 20)) == true)
        precondition(hit("subscription").accessibility.label?.contains("Start") == true)
        precondition(DesktopAppearance.shared.value == production)
        controller.close()
        precondition(controller.window?.isVisible != true)
        print(
            "Native agent checks passed: local themes, transit sliders/Step/approval/station keys, trace speed/inspection/failure, subscription history/autoplay/reset, narrow pan/AX groups and close."
        )
    }
}
