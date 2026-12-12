import AppKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor enum StatisticalChartGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller)
        }
        func jump(_ index: Int) {
            GalleryCheckSupport.jump(
                controller, card: index, width: controller.surface.bounds.width, frame: frame)
        }
        func hit(_ id: String) -> HitRegion {
            guard let h = frame().hits.first(where: { $0.value == id || $0.keyboardID == id })
            else { preconditionFailure("Missing statistical chart target: \(id)") }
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
                try await Task.sleep(for: .milliseconds(15))
            }
            preconditionFailure("Statistical chart wait expired")
        }
        controller.showWindow(nil)
        try await wait { controller.window?.alphaValue == 1 }
        for (i, keyName) in UILibrary.statisticsKeys.enumerated() {
            jump(78 + i)
            let id = "stat." + keyName
            controller.handle(hit(id))
            controller.surface.keyDown(with: key(115))
            let first = hit(id).accessibility.label ?? ""
            precondition(!first.isEmpty)
            controller.surface.keyDown(with: key(119))
            let last = hit(id).accessibility.label ?? ""
            precondition(first != last)
            let group = (controller.surface.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }.first { $0.accessibilityLabel() == last }
            precondition(group?.accessibilityRole() == .group)
            controller.surface.keyDown(with: key(53))
            let empty = hit(id).accessibility.label
            let mark = hit(id + ".1"),
                p = NSPoint(
                    x: mark.rect.x + mark.rect.width / 2, y: mark.rect.y + mark.rect.height / 2)
            controller.surface.mouseMoved(with: mouse(.mouseMoved, p))
            let hovered = hit(id).accessibility.label
            precondition(hovered != empty)
            controller.surface.mouseDown(with: mouse(.leftMouseDown, p))
            controller.surface.mouseUp(with: mouse(.leftMouseUp, p))
            controller.surface.mouseExited(with: mouse(.mouseMoved, p))
            precondition(hit(id).accessibility.label == hovered)
            let outside = NSPoint(x: hit(id).rect.x + 8, y: hit(id).rect.y - 8)
            controller.surface.mouseDown(with: mouse(.leftMouseDown, outside))
            controller.surface.mouseUp(with: mouse(.leftMouseUp, outside))
            precondition(
                hit(id).accessibility.label == empty,
                "Clicking outside must clear statistical inspection")
            controller.handle(hit(id + ".1"))
            if keyName == "errors" {
                controller.handle(hit(id + ".mode.0"))
                precondition(hit(id + ".mode.0").accessibility.checked == true)
                let sd = hit(id).accessibility.label
                controller.surface.keyDown(with: key(124))
                precondition(hit(id + ".mode.1").accessibility.checked == true)
                precondition(hit(id).accessibility.label != sd)
            } else if keyName == "box" {
                for mode in 0..<3 {
                    controller.handle(hit(id + ".mode.\(mode)"))
                    precondition(hit(id + ".mode.\(mode)").accessibility.checked == true)
                }
                try await wait { frame().hits.contains { $0.value.hasPrefix(id + ".outlier.") } }
                let out = frame().hits.first { $0.value.hasPrefix(id + ".outlier.") }!
                controller.handle(out)
                precondition(hit(id).accessibility.label != hovered)
            } else {
                let slider = hit("slider:stat.density.bins"),
                    p = NSPoint(
                        x: slider.rect.x + slider.rect.width / 2,
                        y: slider.rect.y + slider.rect.height / 2)
                controller.surface.mouseDown(with: mouse(.leftMouseDown, p))
                controller.surface.mouseDragged(
                    with: mouse(
                        .leftMouseDragged,
                        NSPoint(x: slider.rect.x + slider.rect.width - 10, y: p.y)))
                controller.surface.mouseUp(
                    with: mouse(
                        .leftMouseUp, NSPoint(x: slider.rect.x + slider.rect.width - 10, y: p.y)))
                controller.surface.keyDown(with: key(115))
                precondition(hit("slider:stat.density.bins").slider?.value == 6)
                precondition(
                    frame().hits.filter {
                        $0.value.hasPrefix(id + ".")
                            && Int($0.value.split(separator: ".").last ?? "") != nil
                    }.count == 6)
                let ax = (controller.surface.accessibilityChildren() ?? []).compactMap {
                    $0 as? NSAccessibilityElement
                }.first { $0.accessibilityRole() == .slider && $0.accessibilityLabel() == "Bins" }!
                precondition(ax.accessibilityPerformIncrement())
                try await wait { hit("slider:stat.density.bins").slider?.value == 7 }
                precondition(ax.accessibilityPerformDecrement())
                try await wait { hit("slider:stat.density.bins").slider?.value == 6 }
                controller.surface.keyDown(with: key(119))
                precondition(hit("slider:stat.density.bins").slider?.value == 40)
                precondition(
                    frame().hits.filter {
                        $0.value.hasPrefix(id + ".")
                            && Int($0.value.split(separator: ".").last ?? "") != nil
                    }.count == 40)
            }
            controller.handle(hit(id))
            controller.surface.keyDown(with: key(115))
            let before = hit(id).accessibility.label
            controller.handle(hit(id + ".resample"))
            controller.handle(hit(id))
            controller.surface.keyDown(with: key(115))
            precondition(
                hit(id).accessibility.label != before,
                "Resample must update authoritative sample statistics")
        }
        controller.window?.setContentSize(NSSize(width: 390, height: 780))
        try await wait { controller.surface.bounds.width == 390 }
        for i in 0..<3 {
            jump(78 + i)
            precondition(hit("stat." + UILibrary.statisticsKeys[i]).rect.width >= 280)
        }
        controller.close()
        print(
            "Native statistical-chart checks passed: modes, keyboard/group inspection, real hover/click retention, outliers, density slider drag/Home/End and bin counts, resampling and narrow layout."
        )
    }
}
