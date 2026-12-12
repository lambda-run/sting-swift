import AppKit
import StingRender
import OneShotUICatalogSupport

@MainActor enum CompactChartGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller, width: 920, height: 780)
        }
        func jump(_ card: Int) {
            GalleryCheckSupport.jump(controller, card: card, width: 920, frame: frame)
        }
        func hit(_ id: String) -> HitRegion {
            guard
                let h = frame().hits.first(where: {
                    $0.value == id && $0.accessibility.hidden != true
                })
            else { preconditionFailure("Missing chart hit: \(id)") }
            return h
        }
        func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber,
                modifiers: modifiers)
        }
        controller.showWindow(nil)
        for _ in 0..<200 where controller.window?.alphaValue != 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        jump(55)
        controller.handle(hit("compact.donut.1"))
        precondition(hit("compact.donut.1").accessibility.checked == true)
        controller.surface.keyDown(with: key(124))
        precondition(hit("compact.donut.2").accessibility.checked == true)
        controller.surface.keyDown(with: key(53))
        precondition(
            !frame().hits.contains {
                $0.value.hasPrefix("compact.donut.") && $0.accessibility.checked == true
            })
        let
            body = UILibrary.compactBody(
                55, width: 920, scroll: UILibrary.card(55, width: 920).y - UILibrary.contentTop + 8),
            plotWidth = min(132, body.width * 0.44)
        let point = CGPoint(x: body.x + plotWidth / 2 + 45, y: body.y + plotWidth / 2)
        let mouse = NSEvent.mouseEvent(
            with: .leftMouseDown, location: controller.surface.convert(point, to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: controller.window!.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        controller.surface.mouseDown(with: mouse)
        precondition(hit("compact.donut.0").accessibility.checked == true)
        controller.handle(hit("compact.update.donut"))
        try await Task.sleep(for: .milliseconds(800))
        _ = frame()
        precondition(hit("compact.donut.1").accessibility.label?.contains("46") == true)
        jump(56)
        controller.handle(hit("compact.update.gauge"))
        precondition(hit("compact.gauge").accessibility.label == "Capacity used: 94")
        jump(57)
        controller.handle(hit("compact.spark.0"))
        controller.surface.keyDown(with: key(119))
        precondition(hit("compact.spark.11").accessibility.checked == true)
        controller.handle(hit("compact.update.spark"))
        try await Task.sleep(for: .milliseconds(800))
        _ = frame()
        precondition(hit("compact.spark.11").accessibility.label?.hasSuffix("44") == true)
        jump(58)
        controller.handle(hit("compact.heat.3"))
        controller.surface.keyDown(with: key(125))
        precondition(hit("compact.heat.11").accessibility.checked == true)
        controller.surface.keyDown(with: key(115))
        precondition(hit("compact.heat.8").accessibility.checked == true)
        controller.surface.keyDown(with: key(119, [.control]))
        precondition(hit("compact.heat.39").accessibility.checked == true)
        controller.handle(hit("compact.update.heat"))
        _ = frame()
        controller.close()
        print(
            "Native compact chart checks passed: donut legend/ring hit, arrows and Escape; live gauge; sparkline readout/end/update; heatmap row/grid navigation and updates."
        )
    }
}
