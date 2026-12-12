import AppKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor enum ComparisonChartGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller, width: 920, height: 780)
        }
        func jump(_ index: Int) {
            GalleryCheckSupport.jump(controller, card: index, width: 920, frame: frame)
        }
        func hit(_ id: String) -> HitRegion {
            guard let h = frame().hits.first(where: { $0.value == id }) else {
                preconditionFailure("Missing comparison chart: \(id)")
            }
            return h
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
        controller.showWindow(nil)
        for _ in 0..<200 where controller.window?.alphaValue != 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        for (offset, name) in UILibrary.comparisonKeys.enumerated() {
            let id = "more." + name
            jump(67 + offset)
            controller.handle(hit(id))
            controller.surface.keyDown(with: key(119))
            let last = hit(id).accessibility.label ?? ""
            precondition(
                last.hasPrefix(
                    name == "waterfall"
                        ? "End:"
                        : name == "radar" ? "Scale:" : name == "funnel" ? "Paid:" : "Retention:"))
            controller.surface.keyDown(with: key(115))
            precondition(
                hit(id).accessibility.label?.hasPrefix(
                    name == "waterfall"
                        ? "Start:"
                        : name == "radar" ? "Speed:" : name == "funnel" ? "Visits:" : "Revenue:")
                    == true)
            controller.surface.keyDown(with: key(53))
            precondition(controller.window?.isVisible == true)
            if name == "radar" {
                let body = hit(id).rect,
                    point = UIRadarChart.vertex(2, count: 6, fraction: 0.8, in: body),
                    native = NSPoint(x: point.x, y: point.y)
                controller.surface.mouseMoved(with: mouse(.mouseMoved, native))
                precondition(hit(id).accessibility.label == "Cost: Ours 70, Competitor 45")
                controller.surface.mouseDown(with: mouse(.leftMouseDown, native))
                controller.surface.mouseUp(with: mouse(.leftMouseUp, native))
                controller.surface.mouseExited(with: mouse(.mouseMoved, native))
                precondition(hit(id).accessibility.label?.hasPrefix("Cost:") == true)
            } else {
                let item = hit(id + ".1"),
                    point = NSPoint(
                        x: item.rect.x + item.rect.width / 2, y: item.rect.y + item.rect.height / 2)
                controller.surface.mouseMoved(with: mouse(.mouseMoved, point))
                precondition(
                    hit(id).accessibility.label?.hasPrefix(
                        name == "waterfall" ? "New:" : name == "funnel" ? "Signups:" : "Margin:")
                        == true)
                controller.handle(item)
                controller.surface.mouseExited(with: mouse(.mouseMoved, point))
            }
            if name == "funnel" {
                let body = hit(id).rect, point = NSPoint(x: body.x + 8, y: body.y + 230)
                controller.surface.mouseDown(with: mouse(.leftMouseDown, point))
                controller.surface.mouseUp(with: mouse(.leftMouseUp, point))
                precondition(
                    hit(id).accessibility.label?.hasPrefix("Signups:") == true,
                    "A click within the lower chart body must retain its selection")
            }
            controller.handle(hit("more.update." + name))
            controller.handle(hit(id))
            controller.surface.keyDown(with: key(119))
            let after = hit(id).accessibility.label ?? ""
            precondition(
                after.contains(
                    name == "waterfall"
                        ? "78"
                        : name == "radar"
                            ? "Ours 80"
                            : name == "funnel"
                                ? Double(1250).formatted(.number.precision(.fractionLength(0...1)))
                                : "actual 92"))
            let group = (controller.surface.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }.first { $0.accessibilityLabel() == after }
            precondition(group?.accessibilityRole() == .group)
        }
        print(
            "Native comparison-chart checks passed: four chart groups, Home/End/Escape, exact radar sector hover/click, other mark hover, updated values and native accessibility summaries."
        )
    }
}
