import AppKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor enum InferenceChartGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller)
        }
        func jump(_ index: Int) {
            GalleryCheckSupport.jump(
                controller, card: index, width: controller.surface.bounds.width, frame: frame)
        }
        func hit(_ id: String) -> HitRegion {
            guard let h = frame().hits.first(where: { $0.value == id }) else {
                preconditionFailure("Missing inference chart target: \(id)")
            }
            return h
        }
        func key(_ code: UInt16) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber)
        }
        func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: controller.surface.convert(p, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func wait(_ condition: () -> Bool) async throws {
            let end = ProcessInfo.processInfo.systemUptime + 4
            while ProcessInfo.processInfo.systemUptime < end {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(15))
            }
            preconditionFailure("Native inference-chart wait expired")
        }
        controller.showWindow(nil)
        try await wait { controller.window?.alphaValue == 1 }
        for (i, keyName) in UILibrary.inferenceKeys.enumerated() {
            let id = "stat." + keyName
            jump(81 + i)
            controller.handle(hit(id))
            controller.surface.keyDown(with: key(115))
            let first = hit(id).accessibility.label ?? ""
            controller.surface.keyDown(with: key(119))
            let last = hit(id).accessibility.label ?? ""
            precondition(!first.isEmpty && first != last)
            if keyName == "forest" {
                precondition(first.hasPrefix("New users:") && last.hasPrefix("Pooled"))
            }
            if keyName == "polar" {
                precondition(first.hasPrefix("Email,") && last.hasPrefix("Docs,"))
            }
            let accessible = (controller.surface.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }.first { $0.accessibilityLabel() == last }
            precondition(accessible?.accessibilityRole() == .group)
            controller.surface.keyDown(with: key(53))
            let empty = hit(id).accessibility.label
            if keyName == "regression" {
                let a = hit(id + ".5").rect, b = hit(id + ".35").rect,
                    p = NSPoint(x: a.x + a.width / 2, y: a.y + a.height / 2),
                    q = NSPoint(x: b.x + b.width / 2, y: b.y + b.height / 2)
                controller.surface.mouseDown(with: mouse(.leftMouseDown, p))
                controller.surface.mouseDragged(with: mouse(.leftMouseDragged, q))
                let
                    plot = UIRegressionChart.layout(
                        UILibraryStatisticsState.initial.regression, in: hit(id).rect
                    ).plot, left = NSPoint(x: plot.x - 30, y: plot.y - 20),
                    right = NSPoint(x: plot.x + plot.width + 30, y: plot.y + plot.height + 20)
                controller.surface.mouseDragged(with: mouse(.leftMouseDragged, left))
                precondition(hit(id).accessibility.label == first)
                controller.surface.mouseDragged(with: mouse(.leftMouseDragged, right))
                precondition(hit(id).accessibility.label == last)
                controller.surface.mouseUp(with: mouse(.leftMouseUp, right))
                controller.surface.mouseExited(with: mouse(.mouseMoved, right))
                precondition(hit(id).accessibility.label?.contains("fitted y") == true)
                precondition(hit(id).accessibility.label?.contains("prediction") == true)
                controller.handle(hit(id + ".prediction"))
                precondition(hit(id + ".prediction").accessibility.checked == false)
                precondition(hit(id).accessibility.label?.contains("prediction") != true)
                controller.handle(hit(id + ".prediction"))
                precondition(hit(id + ".prediction").accessibility.checked == true)
            } else if keyName == "polar" {
                let geometry = UIPolarAreaChart.layout(UIPolarAreaChart.example, in: hit(id).rect),
                    mark = geometry.marks[0], angle = (mark.start + mark.end) / 2
                let p = NSPoint(
                    x: geometry.center.x + cos(angle) * mark.radius * 0.6,
                    y: geometry.center.y + sin(angle) * mark.radius * 0.6)
                let compose = controller.surface.compose!
                var compositions = 0
                controller.surface.compose = { width, height in
                    compositions += 1
                    return compose(width, height)
                }
                try await wait {
                    let beforeHover = compositions
                    controller.surface.mouseMoved(with: mouse(.mouseMoved, p))
                    precondition(
                        compositions == beforeHover,
                        "Hover must queue a redraw without synchronously composing extra frames")
                    return hit(id).accessibility.label?.hasPrefix("Email,") == true
                }
                controller.surface.compose = compose
                controller.surface.mouseDown(with: mouse(.leftMouseDown, p))
                controller.surface.mouseUp(with: mouse(.leftMouseUp, p))
                controller.surface.mouseExited(with: mouse(.mouseMoved, p))
                precondition(hit(id).accessibility.label?.contains("42") == true)
                let docs = geometry.marks[4], mid = (docs.start + docs.end) / 2,
                    blank = NSPoint(
                        x: geometry.center.x + cos(mid) * geometry.radius * 0.92,
                        y: geometry.center.y + sin(mid) * geometry.radius * 0.92)
                controller.surface.keyDown(with: key(53))
                controller.surface.mouseMoved(with: mouse(.mouseMoved, blank))
                precondition(
                    hit(id).accessibility.label == empty,
                    "Empty radial space must not select a slice")
                controller.handle(hit(id + ".replay"))
                controller.handle(hit(id))
                controller.surface.keyDown(with: key(115))
                precondition(hit(id).accessibility.label == first)
            } else {
                let target = hit(id + ".1").rect,
                    p = NSPoint(x: target.x + target.width / 2, y: target.y + target.height / 2)
                controller.surface.mouseMoved(with: mouse(.mouseMoved, p))
                let hovered = hit(id).accessibility.label
                precondition(hovered != empty)
                controller.surface.mouseDown(with: mouse(.leftMouseDown, p))
                controller.surface.mouseUp(with: mouse(.leftMouseUp, p))
                controller.surface.mouseExited(with: mouse(.mouseMoved, p))
                precondition(hit(id).accessibility.label == hovered)
            }
            let outside = NSPoint(x: hit(id).rect.x + 8, y: hit(id).rect.y - 8)
            controller.surface.mouseDown(with: mouse(.leftMouseDown, outside))
            controller.surface.mouseUp(with: mouse(.leftMouseUp, outside))
            precondition(hit(id).accessibility.label == empty)
            if keyName != "polar" {
                controller.handle(hit(id))
                controller.surface.keyDown(with: key(115))
                let before = hit(id).accessibility.label
                controller.handle(hit(id + ".resample"))
                controller.handle(hit(id))
                controller.surface.keyDown(with: key(115))
                precondition(hit(id).accessibility.label != before)
            }
        }
        controller.window?.setContentSize(NSSize(width: 390, height: 780))
        try await wait { controller.surface.bounds.width == 390 }
        for (i, keyName) in UILibrary.inferenceKeys.enumerated() {
            jump(81 + i)
            controller.handle(hit("stat." + keyName))
            controller.surface.keyDown(with: key(119))
            precondition(hit("stat." + keyName).rect.width >= 280)
        }
        controller.close()
        print(
            "Native inference-chart checks passed: regression drag and prediction toggle, weighted/pooled forest inspection, precise polar wedge and empty-space hover, keyboard, AX groups, outside clearing, resampling/replay and narrow layout."
        )
    }
}
