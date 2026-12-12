import AppKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor enum DistributionChartGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller)
        }
        func jump(_ index: Int) {
            GalleryCheckSupport.jump(
                controller, card: index, width: controller.surface.bounds.width, frame: frame)
        }
        func hit(_ id: String) -> HitRegion {
            guard let hit = frame().hits.first(where: { $0.value == id }) else {
                preconditionFailure("Missing distribution chart target: \(id)")
            }
            return hit
        }
        func key(_ code: UInt16) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber)
        }
        func mouse(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: controller.surface.convert(point, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0)!
        }
        func wait(_ condition: () -> Bool) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + 4
            while ProcessInfo.processInfo.systemUptime < deadline {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(15))
            }
            preconditionFailure("Native distribution chart wait expired")
        }
        controller.showWindow(nil)
        try await wait { controller.window?.alphaValue == 1 }
        for (index, keyName) in UILibrary.distributionKeys.enumerated() {
            let id = "more." + keyName
            jump(75 + index)
            controller.handle(hit(id))
            controller.surface.keyDown(with: key(115))
            let first = hit(id).accessibility.label ?? ""
            precondition(!first.isEmpty)
            if keyName == "stacked" { precondition(first.contains("Jan") && first.contains("25")) }
            controller.surface.keyDown(with: key(119))
            let last = hit(id).accessibility.label ?? ""
            precondition(last != first)
            if keyName == "stacked" { precondition(last.contains("Aug") && last.contains("56")) }
            let group = (controller.surface.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }.first { $0.accessibilityLabel() == last }
            precondition(group?.accessibilityRole() == .group)
            controller.surface.keyDown(with: key(53))
            let unselected = hit(id).accessibility.label
            let target = hit(id + ".3"),
                point = NSPoint(
                    x: target.rect.x + target.rect.width / 2,
                    y: target.rect.y + target.rect.height / 2)
            controller.surface.mouseMoved(with: mouse(.mouseMoved, point))
            let hovered = hit(id).accessibility.label
            precondition(hovered != unselected)
            controller.surface.mouseDown(with: mouse(.leftMouseDown, point))
            controller.surface.mouseUp(with: mouse(.leftMouseUp, point))
            controller.surface.mouseExited(with: mouse(.mouseMoved, point))
            precondition(hit(id).accessibility.label == hovered)
            controller.handle(hit("more.replay." + keyName))
            controller.handle(hit(id))
            controller.surface.keyDown(with: key(115))
            precondition(
                hit(id).accessibility.label == first, "Replay must preserve the exact chart data")
        }
        controller.window?.setContentSize(NSSize(width: 390, height: 780))
        try await wait { controller.surface.bounds.width == 390 }
        for (index, keyName) in UILibrary.distributionKeys.enumerated() {
            jump(75 + index)
            let id = "more." + keyName, group = hit(id)
            precondition(group.rect.width >= 280)
            controller.handle(group)
            controller.surface.keyDown(with: key(119))
            precondition(hit(id).accessibility.label?.isEmpty == false)
            precondition(
                frame().hits.filter { $0.value.hasPrefix(id + ".") }.allSatisfy {
                    $0.accessibility.hidden == true
                })
        }
        controller.close()
        print(
            "Native distribution-chart checks passed: stacked totals, histogram/candle inspection, Home/End/Escape, real pointer hover/click retention, replay data stability, native accessibility groups and narrow layout."
        )
    }
}
