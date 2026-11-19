import AppKit
import MetalKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI
import OneShotUIAppKit

@MainActor private final class MenuMaterialFixture {
    var appearance = Appearance()
    var blur = true
}

@MainActor enum ContextMenuGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller, width: 920, height: 780)
        }
        func popup(_ title: String = "Planning notes actions") -> NSWindow? {
            NSApp.windows.first { $0.title == title && $0.isVisible }
        }
        func canvas(_ title: String = "Planning notes actions") -> MTKView {
            popup(title)!.contentView!.subviews.compactMap { $0 as? MTKView }.first!
        }
        func item(_ title: String, _ panel: String = "Planning notes actions")
            -> NSAccessibilityElement
        {
            (canvas(panel).accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }.first { $0.accessibilityLabel() == title }!
        }
        func key(_ code: UInt16, _ text: String = "", _ title: String = "Planning notes actions") {
            let window = popup(title)!
            canvas(title).keyDown(
                with: NativeCheckSupport.key(code, windowNumber: window.windowNumber, characters: text,
                ignoringModifiers: text))
        }
        func wait(_ condition: () -> Bool, line: Int = #line) async throws {
            for _ in 0..<180 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure(
                "Context-menu native check timed out at \(line): \(NSApp.windows.filter(\.isVisible).map { $0.title+": "+String(describing:$0.alphaValue) })"
            )
        }
        controller.showWindow(nil)
        try await wait {
            controller.window?.isVisible == true && controller.window?.alphaValue == 1
        }
        controller.window?.makeKeyAndOrderFront(nil)
        controller.scroll(100_000)
        _ = frame()
        let target = frame().hits.first { $0.value == "context.trigger" }!.rect
        let point = controller.surface.convert(NSPoint(x: target.x + 40, y: target.y + 30), to: nil)
        func mouse(_ type: NSEvent.EventType, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: modifiers, timestamp: 0,
                windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 0)!
        }
        controller.surface.rightMouseDown(with: mouse(.rightMouseDown))
        try await wait { popup() != nil }
        let root = popup()!
        precondition(
            root.isOpaque == false
                && root.contentView!.subviews.contains { $0 is NSVisualEffectView })
        try await wait { root.alphaValue == 1 }
        precondition(
            item("Move to archive").isAccessibilityEnabled() == false
                && !item("Move to archive").accessibilityPerformPress())
        precondition(item("Show preview").accessibilityPerformPress())
        try await wait {
            (item("Show preview").accessibilityValue() as? NSNumber)?.boolValue == false
        }
        precondition(popup() != nil)
        key(115)
        key(1, "s")
        key(31, "o")
        key(124)
        try await wait { popup("Sort by") != nil }
        let child = popup("Sort by")!
        precondition(root.alphaValue == 1, "Opening a submenu must not fade the parent again")
        precondition((root.screen?.visibleFrame ?? .zero).contains(child.frame))
        key(125, "", "Sort by")
        key(36, "", "Sort by")
        try await wait {
            (item("Recently edited", "Sort by").accessibilityValue() as? NSNumber)?.boolValue
                == true
        }
        precondition(
            (item("Name", "Sort by").accessibilityValue() as? NSNumber)?.boolValue == false
                && popup("Sort by") != nil)
        key(53, "", "Sort by")
        try await wait { popup("Sort by") == nil && popup() != nil }
        key(53)
        try await wait { popup() == nil }
        precondition(controller.window?.firstResponder === controller.surface)
        if NSApp.isActive { precondition(controller.window?.isKeyWindow == true) }
        controller.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 0,
                windowNumber: controller.window!.windowNumber, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: false, keyCode: 109)!)
        try await wait { popup() != nil }
        key(115)
        key(125)
        key(36)
        try await wait { popup() == nil }
        precondition(
            frame().commands.contains {
                if case .text(_, let text, _, _, _) = $0 {
                    return text == "Created Planning notes copy 1."
                }
                return false
            })
        controller.surface.mouseDown(with: mouse(.leftMouseDown, [.control]))
        try await wait { popup() != nil }
        controller.scroll(-100_000)
        try await wait { popup() == nil }
        controller.scroll(100_000)
        controller.handle(frame().hits.first { $0.value == "context.trigger" }!)
        try await wait { popup() != nil }
        let originalOrigin = controller.window!.frame.origin
        controller.window?.setFrameOrigin(NSPoint(x: originalOrigin.x + 12, y: originalOrigin.y))
        try await wait { popup() == nil }
        controller.window?.setFrameOrigin(originalOrigin)
        controller.handle(frame().hits.first { $0.value == "context.trigger" }!)
        try await wait { popup() != nil }
        controller.window?.setContentSize(NSSize(width: 940, height: 800))
        try await wait { popup() == nil }
        controller.window?.setContentSize(NSSize(width: 920, height: 780))
        _ = frame()
        let configuration = MenuMaterialFixture()
        configuration.appearance.glass = true
        configuration.appearance.setGlassOpacity(0.08)
        let independent = NativeContextMenu(
            items: UILibrary.contextItems(UILibraryState()), label: "Material check",
            resolveInk: { configuration.appearance.resolve($0, reduceTransparency: false) },
            glass: { true }, blur: { configuration.blur }, reducedMotion: { true }, textScale: { 2 }
        )
        defer { independent.close() }
        try independent.show(at: NSPoint(x: 100, y: 100), in: controller.surface)
        let material = popup("Material check")!
        precondition(
            material.alphaValue == 1 && abs(material.frame.width - 472) < 1
                && material.isOpaque == false)
        let effect = material.contentView!.subviews.compactMap { $0 as? NSVisualEffectView }.first!
        precondition(!effect.isHidden && effect.state == .active)
        configuration.blur = false
        configuration.appearance.setGlassOpacity(0.95)
        independent.refreshAppearance()
        precondition(effect.isHidden && material.isVisible)
        independent.close()
        controller.handle(frame().hits.first { $0.value == "context.trigger" }!)
        try await wait { popup() != nil }
        controller.close()
        try await wait { popup() == nil }
        print(
            "Native context-menu checks passed: right-click, Control-click, Shift+F10, disabled AX, checkbox/radio persistence, typeahead, submenus, parent opacity, viewport fit, focus restoration, action dispatch, scroll/move/resize cleanup, independent consumer, 200% scale, reduced motion, glass/blur controls and owner close."
        )
    }
}
