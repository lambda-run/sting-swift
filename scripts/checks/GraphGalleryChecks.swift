import AppKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor enum GraphGalleryChecks {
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
                preconditionFailure("Missing graph hit: \(id)")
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
        func wait(line: Int = #line, seconds: Double = 4, _ condition: () -> Bool) async throws {
            let end = ProcessInfo.processInfo.systemUptime + seconds
            while ProcessInfo.processInfo.systemUptime < end {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(15))
            }
            preconditionFailure("Graph wait failed at line \(line)")
        }
        controller.showWindow(nil)
        try await wait { controller.window?.alphaValue == 1 }
        jump(93)
        let sankeyBody = hit("graphs.sankey").rect
        let geometry = UILibrary.sankey.layout(in: sankeyBody), ribbon = geometry.ribbons.first!
        let curve = ribbon.top(at: 0.08),
            sankeyPoint = NSPoint(x: curve.x, y: curve.y + ribbon.thickness / 2)
        controller.surface.mouseMoved(with: mouse(.mouseMoved, sankeyPoint))
        precondition(hit("graphs.sankey").accessibility.label == "Organic → Signed up · 30%")
        controller.surface.mouseDown(with: mouse(.leftMouseDown, sankeyPoint))
        controller.surface.mouseUp(with: mouse(.leftMouseUp, sankeyPoint))
        controller.surface.mouseExited(with: mouse(.mouseMoved, sankeyPoint))
        precondition(hit("graphs.sankey").accessibility.label == "Organic → Signed up · 30%")
        controller.surface.keyDown(with: key(119))
        precondition(hit("graphs.sankey").accessibility.label == "Paid → Browsing · 8%")
        controller.surface.keyDown(with: key(115))
        precondition(hit("graphs.sankey").accessibility.label == "Organic, source, 60%")
        controller.surface.keyDown(with: key(53))
        precondition(hit("graphs.sankey").accessibility.label?.hasPrefix("Sankey diagram.") == true)
        precondition(controller.window?.isVisible == true)
        controller.handle(hit("graphs.sankey.replay"))
        jump(72)
        let node = frame().hits.first { $0.value.hasPrefix("graphs.network.node.") }!,
            id = node.value,
            p = NSPoint(x: node.rect.x + node.rect.width / 2, y: node.rect.y + node.rect.height / 2)
        controller.surface.mouseMoved(with: mouse(.mouseMoved, p))
        precondition(hit("graphs.network").accessibility.label == node.accessibility.label)
        controller.scroll(0)
        precondition(hit("graphs.network").accessibility.label?.hasPrefix("Network graph.") == true)
        controller.surface.mouseDown(with: mouse(.leftMouseDown, p))
        controller.surface.mouseDragged(
            with: mouse(.leftMouseDragged, NSPoint(x: p.x + 32, y: p.y + 16)))
        let dragged = hit(id).rect
        precondition(hypot(dragged.x - node.rect.x, dragged.y - node.rect.y) > 20)
        controller.surface.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: p.x + 32, y: p.y + 16)))
        controller.surface.mouseExited(with: mouse(.mouseMoved, p))
        controller.surface.keyDown(with: key(119))
        precondition(hit("graphs.network").accessibility.label?.hasPrefix("Network graph.") != true)
        controller.surface.keyDown(with: key(53))
        precondition(hit("graphs.network").accessibility.label?.hasPrefix("Network graph.") == true)
        controller.handle(hit("graphs.network.shuffle"))
        jump(73)
        controller.handle(hit("graphs.flow.canvas"))
        controller.surface.keyDown(with: key(115))
        precondition(
            hit("graphs.flow.canvas").accessibility.label?.contains("Selected Receive,") == true)
        let flowNode = frame().hits.first { $0.value.hasPrefix("graphs.flow.node.") }!,
            flowID = flowNode.value,
            fp = NSPoint(
                x: flowNode.rect.x + flowNode.rect.width / 2,
                y: flowNode.rect.y + flowNode.rect.height / 2)
        controller.surface.mouseDown(with: mouse(.leftMouseDown, fp))
        controller.surface.mouseDragged(
            with: mouse(.leftMouseDragged, NSPoint(x: fp.x + 16, y: fp.y)))
        controller.surface.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: fp.x + 16, y: fp.y)))
        precondition(abs(hit(flowID).rect.x - flowNode.rect.x) > 10)
        let canvas = hit("graphs.flow.canvas").rect,
            pan = NSPoint(x: canvas.x + 2, y: canvas.y + 2), before = hit(flowID).rect
        controller.surface.mouseDown(with: mouse(.leftMouseDown, pan))
        controller.surface.mouseDragged(
            with: mouse(.leftMouseDragged, NSPoint(x: pan.x + 10, y: pan.y + 5)))
        controller.surface.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: pan.x + 10, y: pan.y + 5)))
        precondition(abs(hit(flowID).rect.x - before.x - 10) < 1)
        precondition(
            controller.surface.magnifyAction?(
                0.15, CGPoint(x: canvas.x + canvas.width / 2, y: canvas.y + canvas.height / 2))
                == true)
        let wheel = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 12, wheel2: 0,
            wheel3: 0)!
        wheel.flags = .maskControl
        precondition(
            controller.surface.wheelEventAction?(
                NSEvent(cgEvent: wheel)!, CGPoint(x: canvas.x + 80, y: canvas.y + 50)) == true)
        controller.handle(hit("graphs.flow.fit"))
        controller.handle(hit("graphs.flow.run"))
        try await wait(seconds: UIProcessFlow.example().totalDuration + 3) {
            hit("graphs.flow.canvas").accessibility.label?.contains("Completed in") == true
        }
        controller.handle(hit("graphs.flow.reset"))
        precondition(hit("graphs.flow.canvas").accessibility.label?.contains("Completed in") != true)
        jump(74)
        for _ in 0..<4 { controller.handle(hit("graphs.workflow.enqueue")) }
        controller.handle(hit("graphs.workflow.pause"))
        precondition(hit("graphs.workflow").accessibility.label?.contains("Paused") == true)
        for _ in 0..<40
        where !frame().hits.contains(where: { $0.value == "graphs.workflow.approve" }) {
            controller.handle(hit("graphs.workflow.step"))
        }
        precondition(frame().hits.contains { $0.value == "graphs.workflow.approve" })
        controller.handle(hit("graphs.workflow.approve"))
        precondition(
            frame().hits.contains {
                $0.value.hasPrefix("graphs.workflow.job.")
                    && $0.accessibility.label?.contains("completed") == true
            })
        for _ in 0..<40
        where !frame().hits.contains(where: { $0.value == "graphs.workflow.reject" }) {
            controller.handle(hit("graphs.workflow.step"))
        }
        controller.handle(hit("graphs.workflow.reject"))
        controller.handle(hit("graphs.workflow"))
        controller.surface.keyDown(with: key(115))
        precondition(hit("graphs.workflow").accessibility.label?.contains("Job #1") == true)
        controller.handle(hit("graphs.workflow.reset"))
        precondition(hit("graphs.workflow").accessibility.label?.contains("0 active jobs") == true)
        controller.handle(hit("graphs.workflow.enqueue"))
        precondition(hit("graphs.workflow").accessibility.label?.contains("Build · work") == true)
        controller.window?.orderOut(nil)
        try await Task.sleep(for: .milliseconds(1600))
        controller.showWindow(nil)
        precondition(
            hit("graphs.workflow").accessibility.label?.contains("Build · work") == true,
            "Hidden window time must not advance workflow jobs")
        controller.handle(hit("graphs.workflow.reset"))
        controller.window?.setContentSize(NSSize(width: 390, height: 780))
        try await wait { controller.surface.bounds.width == 390 }
        jump(73)
        controller.handle(hit("graphs.flow.fit"))
        precondition(hit("graphs.flow.canvas").rect.width > 200)
        jump(74)
        controller.handle(hit("graphs.workflow.enqueue"))
        precondition(frame().hits.contains { $0.value.hasPrefix("graphs.workflow.job.") })
        controller.close()
        print(
            "Native graph checks passed: force-node hover/drag/keys, process drag/pan/pinch/modifier zoom/run/reset, concurrent queue/step/approve/reject/inspection/reset, narrow fit and close."
        )
    }
}
