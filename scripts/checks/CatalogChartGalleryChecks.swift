import AppKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor enum CatalogChartGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller)
        }
        func jump(_ index: Int) {
            GalleryCheckSupport.jump(
                controller, card: index, width: controller.surface.bounds.width, frame: frame)
        }
        func hit(_ id: String) -> HitRegion {
            guard
                let h = frame().hits.first(where: {
                    $0.value == id && $0.accessibility.hidden != true
                }) ?? frame().hits.first(where: { $0.value == id })
            else { preconditionFailure("Missing catalog target: \(id)") }
            return h
        }
        func key(_ code: UInt16) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber)
        }
        func mouse(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: controller.surface.convert(point, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func wait(_ condition: () -> Bool) async throws {
            let end = ProcessInfo.processInfo.systemUptime + 4
            while ProcessInfo.processInfo.systemUptime < end {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            preconditionFailure("Native catalog wait expired")
        }
        controller.showWindow(nil)
        try await wait { controller.window?.alphaValue == 1 }
        for (i, name) in UILibrary.catalogKeys.enumerated() {
            let id = "catalog." + name
            jump(84 + i)
            if name == "treemap" { try await Task.sleep(for: .milliseconds(750)) }
            controller.handle(hit(id))
            controller.surface.keyDown(with: key(115))
            let first = hit(id).accessibility.label ?? ""
            controller.surface.keyDown(with: key(119))
            let last = hit(id).accessibility.label ?? ""
            precondition(
                !first.isEmpty && first != last, "Home/End must inspect different catalog values")
            precondition(
                frame().hits.filter { $0.value == id && $0.accessibility.hidden != true }.count == 1)
            let accessible = (controller.surface.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }.first { $0.accessibilityLabel() == last }
            precondition(accessible?.accessibilityRole() == .group)
            controller.surface.keyDown(with: key(53))
            let empty = hit(id).accessibility.label
            let mark = hit(id + ".1").rect,
                point = NSPoint(x: mark.x + mark.width / 2, y: mark.y + mark.height / 2)
            controller.surface.mouseMoved(with: mouse(.mouseMoved, point))
            let hovered = hit(id).accessibility.label
            precondition(hovered != empty, "Pointer movement must inspect chart data")
            controller.surface.mouseDown(with: mouse(.leftMouseDown, point))
            controller.surface.mouseUp(with: mouse(.leftMouseUp, point))
            controller.surface.mouseExited(with: mouse(.mouseMoved, point))
            precondition(
                hit(id).accessibility.label == hovered, "Selection must survive pointer exit")
            let outside = NSPoint(x: hit(id).rect.x + 8, y: hit(id).rect.y - 8)
            controller.surface.mouseDown(with: mouse(.leftMouseDown, outside))
            controller.surface.mouseUp(with: mouse(.leftMouseUp, outside))
            precondition(hit(id).accessibility.label == empty)
            if name == "treemap" {
                controller.handle(hit(id + ".grow"))
                precondition(hit(id).accessibility.label != empty)
                controller.handle(hit(id + ".auto"))
                precondition(hit(id + ".auto").accessibility.checked == true)
                let before = hit(id).accessibility.label
                try await wait { hit(id).accessibility.label != before }
                controller.handle(hit(id + ".auto"))
                precondition(hit(id + ".auto").accessibility.checked == false)
                controller.handle(hit(id + ".shuffle"))
                controller.handle(hit(id + ".randomise"))
            } else if name == "forecast" {
                controller.handle(hit(id + ".range.7"))
                precondition(hit(id + ".range.7").accessibility.checked == true)
                precondition(hit(id).accessibility.label?.contains("11 categories") == true)
                controller.surface.keyDown(with: key(119))
                precondition(hit(id + ".range.90").accessibility.checked == true)
                precondition(hit(id).accessibility.label?.contains("113 categories") == true)
                controller.surface.keyDown(with: key(115))
                precondition(hit(id + ".range.7").accessibility.checked == true)
                controller.handle(hit(id))
                controller.surface.keyDown(with: key(119))
                precondition(hit(id).accessibility.label?.contains("80% range") == true)
            } else if name == "combo" {
                precondition(empty?.contains("Independent left and right axes") == true)
                controller.handle(hit(id + ".replay"))
            } else {
                controller.handle(hit(id + ".replay"))
                controller.handle(hit(id))
                controller.surface.keyDown(with: key(115))
                let before = hit(id).accessibility.label
                try await wait { hit(id).accessibility.label != before }
                controller.handle(hit(id + ".live"))
                precondition(hit(id + ".live").accessibility.checked == false)
                let paused = hit(id).accessibility.label
                try await Task.sleep(for: .milliseconds(1550))
                precondition(
                    hit(id).accessibility.label == paused, "Live off must stop ticker updates")
                controller.handle(hit(id + ".live"))
                jump(0)
                try await Task.sleep(for: .milliseconds(1550))
                jump(87)
                precondition(
                    hit(id).accessibility.label == paused,
                    "Returning from offscreen must not catch up hidden ticks")
                try await wait { hit(id).accessibility.label != paused }
                let hidden = hit(id).accessibility.label
                controller.window?.orderOut(nil)
                _ = frame()
                try await Task.sleep(for: .milliseconds(1550))
                controller.showWindow(nil)
                _ = frame()
                precondition(
                    hit(id).accessibility.label == hidden, "Hidden windows must pause live data")
                controller.handle(hit(id + ".live"))
            }
        }
        controller.window?.setContentSize(NSSize(width: 390, height: 780))
        try await wait { controller.surface.bounds.width == 390 }
        for (i, name) in UILibrary.catalogKeys.enumerated() {
            jump(84 + i)
            let id = "catalog." + name
            controller.handle(hit(id))
            controller.surface.keyDown(with: key(119))
            precondition(hit(id).rect.width >= 280)
        }
        controller.close()
        precondition(controller.window?.isVisible != true)
        print(
            "Native catalog checks passed: pointer/keyboard inspection, AX groups, outside clearing, treemap reflow and auto-play, forecast range controls, dual-axis combo, ticker live pause/offscreen/hidden resume, narrow layout and close."
        )
    }
}
