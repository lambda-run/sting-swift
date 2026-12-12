import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

@MainActor enum ComponentPortGalleryChecks {
    static func run(_ controller: UILibraryWindow, copied: () -> [String]) async throws {
        let surface = controller.surface
        func frame() -> DisplayList {
            surface.draw()
            var list = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
            controller.render(&list, width: surface.bounds.width, height: surface.bounds.height)
            return list
        }
        func hit(_ id: String, line: Int = #line) -> HitRegion {
            let list = frame()
            guard let region = list.hits.first(where: { $0.value == id }) else {
                let visible = list.hits.filter { $0.accessibility.hidden != true }.map(\.value)
                preconditionFailure(
                    "Missing component target \(id) at line \(line), bounds=\(surface.bounds), visible=\(visible)"
                )
            }
            return region
        }
        func jump(_ index: Int) {
            controller.scroll(-100_000)
            controller.scroll(
                UILibrary.navigationScrollTarget(
                    index, width: surface.bounds.width, height: surface.bounds.height))
            _ = frame()
        }
        func key(_ code: UInt16, type: NSEvent.EventType = .keyDown) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber,
                type: type)
        }
        func mouse(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: surface.convert(point, to: nil), modifierFlags: [],
                timestamp: 0,
                windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1)!
        }
        func wait(line: Int = #line, _ condition: () -> Bool) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + 4
            while ProcessInfo.processInfo.systemUptime < deadline {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            let statuses = frame().hits.filter { $0.value.hasPrefix("hold.confirm") }.map {
                $0.accessibility.label ?? $0.value
            }
            preconditionFailure(
                "Component interaction timed out at line \(line), keyWindow=\(controller.window?.isKeyWindow == true), statuses=\(statuses)"
            )
        }
        func count() -> String? { hit("hold.confirm.result").accessibility.label }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        try await wait { controller.window?.alphaValue == 1 }

        jump(95)
        let button = hit("hold.confirm").rect
        let point = NSPoint(x: button.x + button.width / 2, y: button.y + button.height / 2)
        let ax = (surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        .first { $0.accessibilityLabel() == "Hold to confirm" }!
        precondition(ax.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(100))
        precondition(count() == "Demo confirmations: 0", "AXPress must focus without confirming")
        surface.mouseDown(with: mouse(.leftMouseDown, point))
        try await Task.sleep(for: .milliseconds(120))
        surface.mouseUp(with: mouse(.leftMouseUp, point))
        try await Task.sleep(for: .milliseconds(1300))
        precondition(
            count() == "Demo confirmations: 0", "An early release must never confirm later")
        surface.mouseDown(with: mouse(.leftMouseDown, point))
        try await wait { count() == "Demo confirmations: 1" }
        surface.mouseUp(with: mouse(.leftMouseUp, point))
        precondition(
            count() == "Demo confirmations: 1", "Release after completion must not fire again")

        controller.handle(hit("hold.confirm.reset"))
        controller.handle(hit("hold.confirm"))
        surface.keyDown(with: key(49))
        try await Task.sleep(for: .milliseconds(120))
        surface.keyUp(with: key(49, type: .keyUp))
        try await Task.sleep(for: .milliseconds(1300))
        precondition(count() == "Demo confirmations: 0")
        surface.keyDown(with: key(49))
        try await wait { count() == "Demo confirmations: 1" }
        surface.keyUp(with: key(49, type: .keyUp))
        controller.handle(hit("hold.confirm.reset"))
        surface.mouseDown(with: mouse(.leftMouseDown, point))
        controller.scroll(900)
        try await Task.sleep(for: .milliseconds(1300))
        jump(95)
        precondition(count() == "Demo confirmations: 0", "Scrolling must cancel the hold")

        jump(96)
        controller.handle(hit("install.command.tab.npm"))
        controller.surface.keyDown(with: key(119))
        precondition(hit("install.command.tab.bun").accessibility.checked == true)
        controller.handle(hit("install.command.copy"))
        precondition(copied().last == "bun add " + UILibrary.installPackage)
        precondition(hit("install.command.copy").accessibility.label == "Copied install command")
        controller.handle(hit("install.command.tab.pnpm"))
        controller.handle(hit("install.command.copy"))
        precondition(copied().last == "pnpm add " + UILibrary.installPackage)
        try await wait { hit("install.command.copy").accessibility.label == "Copy install command" }
        let install = hit("install.command.code").rect
        let before = install.y
        surface.pixelScrollAction?(40)
        precondition(abs(hit("install.command.code").rect.y - (before - 40)) < 0.01)

        jump(92)
        controller.handle(hit("thinking.replay"))
        let replayY = hit("thinking.replay").rect.y
        try await Task.sleep(for: .milliseconds(60))
        jump(0)
        try await Task.sleep(for: .milliseconds(1400))
        jump(92)
        precondition(
            !frame().hits.contains { $0.value == "thinking.step.0" },
            "Hidden time must not complete a thinking step")
        try await wait { frame().hits.contains { $0.value == "thinking.step.0" } }
        controller.handle(hit("thinking.step.0"))
        precondition(hit("thinking.step.0").accessibility.expanded == true)
        precondition(
            abs(hit("thinking.replay").rect.y - replayY) < 0.01,
            "Typed details must not move the gallery")
        controller.handle(hit("thinking.header"))
        try await wait { hit("thinking.header").accessibility.expanded == false }
        controller.handle(hit("thinking.header"))
        precondition(hit("thinking.header").accessibility.expanded == true)
        controller.close()
        print(
            "Native component checks passed: hold cancellation and exactly-once pointer/keyboard/AX input, exact install copies and feedback expiry, page scrolling, thinking offscreen pause/disclosure and stable layout."
        )
    }
}
