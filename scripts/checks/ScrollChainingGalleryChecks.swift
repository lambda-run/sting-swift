import OneShotUIAppKit
import StingAppKit
import AppKit
import StingRender
import OneShotUICatalogSupport

@MainActor private final class GalleryWheel: NSEvent {
    let owner: NSWindow, point: NSPoint
    let movement: CGFloat
    let number: Int
    init(_ window: NSWindow, _ point: NSPoint, _ movement: CGFloat) {
        owner = window
        number = window.windowNumber
        self.point = point
        self.movement = movement
        super.init()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { owner }
    override var windowNumber: Int { number }
    override var locationInWindow: NSPoint { point }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var scrollingDeltaY: CGFloat { -movement }
    override var scrollingDeltaX: CGFloat { 0 }
    override var momentumPhase: NSEvent.Phase { [] }
    override var phase: NSEvent.Phase { [] }
}

@MainActor enum ScrollChainingGalleryChecks {
    static func mixedWheelAndPointer(
        _ controller: UILibraryWindow, expectCoalesced: Bool, trace: Bool = false
    ) async throws {
        let window = controller.window as! PointerScrollWindow, surface = controller.surface
        controller.showWindow(nil)
        window.setContentSize(NSSize(width: 1440, height: 900))
        for _ in 0..<200 where window.alphaValue != 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        let width = surface.bounds.width, height = surface.bounds.height
        let offset = UILibrary.navigationScrollTarget(trace ? 89 : 76, width: width, height: height)
        controller.scroll(offset)
        try await Task.sleep(for: .milliseconds(1400))
        window.makeFirstResponder(surface)
        surface.draw()
        let body =
            trace
            ? UILibrary.traceBody(width: width, scroll: offset)
            : UILibrary.comparisonBody(76, width: width, scroll: offset)
        let point = surface.convert(
            NSPoint(x: body.x + body.width * 0.55, y: body.y + body.height / 2), to: nil)
        let compose = surface.compose!
        var compositions = 0, submittedCPU: [Double] = [], batchTime: [Double] = []
        surface.compose = { width, height in
            compositions += 1
            return compose(width, height)
        }
        surface.onFrameSubmitted = { _, duration in submittedCPU.append(duration * 1000) }
        defer {
            surface.onFrameSubmitted = nil
            surface.compose = compose
        }
        var synchronous = 0
        for batch in 0..<48 {
            let start = ProcessInfo.processInfo.systemUptime, before = compositions
            for index in 0..<3 {
                let position = NSPoint(x: point.x + CGFloat(index), y: point.y)
                window.sendEvent(GalleryWheel(window, position, batch < 24 ? 2 : -2))
                let move = NSEvent.mouseEvent(
                    with: .mouseMoved, location: position, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0,
                    pressure: 0)!
                window.sendEvent(move)
                surface.mouseMoved(with: move)
            }
            synchronous += compositions - before
            batchTime.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            try await Task.sleep(for: .milliseconds(16))
        }
        surface.flushDeferredScrollFrame()
        func p95(_ samples: [Double]) -> Double {
            guard !samples.isEmpty else { return 0 }
            return samples.sorted()[Int(Double(samples.count - 1) * 0.95)]
        }
        let name = trace ? "trace waterfall" : "histogram"
        print(
            "Mixed \(name) scroll: \(width) × \(height), 144 wheel/move pairs, synchronous_compositions=\(synchronous), compositions=\(compositions), submitted=\(submittedCPU.count), input_batch_p95_ms=\(p95(batchTime)), submitted_cpu_p95_ms=\(p95(submittedCPU))"
        )
        if expectCoalesced {
            precondition(synchronous == 0, "Pointer movement must not flush a pending wheel frame")
            let move = NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0,
                pressure: 0)!
            let before = compositions
            window.sendEvent(GalleryWheel(window, point, 8))
            surface.mouseMoved(with: move)
            precondition(compositions == before, "Hover must wait for the queued scroll")
            surface.flushDeferredScrollFrame()
            let hitPrefix = trace ? "trace.waterfall.row." : "more.histogram."
            precondition(
                surface.hoveredHit?.value.hasPrefix(hitPrefix) == true,
                "Queued hover must resolve against the updated plot")
        }
    }

    static func profile(_ controller: UILibraryWindow, expectCoalesced: Bool, chart: Int = 81)
        async throws
    {
        let window = controller.window as! PointerScrollWindow, surface = controller.surface
        let chartID =
            chart == 109
            ? "charts.tags.series"
            : (chart == 76 ? "more.histogram" : (chart == 80 ? "stat.density" : "stat.regression"))
        controller.showWindow(nil)
        for _ in 0..<200 where window.alphaValue != 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        controller.scroll(
            UILibrary.card(chart, width: surface.bounds.width).y - UILibrary.contentTop + 8)
        try await Task.sleep(for: .milliseconds(chart == 81 ? 800 : 1400))
        window.makeFirstResponder(surface)
        surface.draw()
        let compose = surface.compose!
        var compositions = 0, compositionMS = 0.0
        surface.compose = { width, height in
            let start = ProcessInfo.processInfo.systemUptime
            let list = compose(width, height)
            compositionMS += (ProcessInfo.processInfo.systemUptime - start) * 1000
            compositions += 1
            return list
        }
        defer {
            surface.compose = compose
            controller.close()
        }
        if chart != 81 {
            try await Task.sleep(for: .milliseconds(350))
            print("Idle chart \(chartID): \(compositions) compositions in 350 ms")
            if expectCoalesced {
                precondition(
                    compositions == 0, "A settled chart must not request idle compositions")
            }
            compositions = 0
            compositionMS = 0
        }
        var initial = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
        controller.render(&initial, width: surface.bounds.width, height: surface.bounds.height)
        let plot = initial.hits.first { $0.value == chartID }!.rect
        let point = surface.convert(
            NSPoint(x: plot.x + plot.width / 2, y: plot.y + plot.height / 2), to: nil)
        let start = ProcessInfo.processInfo.systemUptime
        for index in 0..<120 { window.sendEvent(GalleryWheel(window, point, index < 60 ? 8 : -8)) }
        let dispatchMS = (ProcessInfo.processInfo.systemUptime - start) * 1000,
            synchronous = compositions
        if expectCoalesced {
            precondition(
                synchronous == 0,
                "A wheel burst must accumulate scroll without synchronously drawing every event")
        }
        surface.draw()
        let flushedMS = (ProcessInfo.processInfo.systemUptime - start) * 1000
        var final = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
        controller.render(&final, width: surface.bounds.width, height: surface.bounds.height)
        precondition(
            abs(final.hits.first { $0.value == chartID }!.rect.y - plot.y) < 0.01,
            "Coalescing must preserve every wheel delta")
        precondition(compositions >= 1, "The pending state must draw when the frame is requested")
        print(
            "Scroll burst profile: events=120, synchronous_compositions=\(synchronous), compositions_after_flush=\(compositions), dispatch_ms=\(dispatchMS), flushed_ms=\(flushedMS), composition_ms=\(compositionMS). All deltas preserved."
        )
        if expectCoalesced {
            controller.scroll(-100_000)
            controller.scroll(
                UILibrary.card(30, width: surface.bounds.width).y - UILibrary.contentTop + 8)
            surface.draw()
            window.makeFirstResponder(surface)
            let cell = surface.subviews.compactMap { $0 as? NativeCodeCell }.first!
            precondition(!cell.isHidden)
            let oldPoint = cell.convert(NSPoint(x: 10, y: 12), to: nil)
            window.sendEvent(GalleryWheel(window, oldPoint, 600))
            precondition(!cell.isHidden, "The queued scroll has not composed native placements yet")
            let click = NSEvent.mouseEvent(
                with: .leftMouseDown, location: oldPoint, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)!
            window.sendEvent(click)
            precondition(
                cell.isHidden && window.firstResponder !== cell,
                "The window must flush scroll placement before targeting a native control")
            let up = NSEvent.mouseEvent(
                with: .leftMouseUp, location: oldPoint, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 0)!
            window.sendEvent(up)
            print("Immediate post-scroll native hit testing passed.")
            controller.scroll(-100_000)
            controller.scroll(
                UILibrary.card(80, width: surface.bounds.width).y - UILibrary.contentTop + 8)
            surface.draw()
            window.makeFirstResponder(surface)
            var list = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
            controller.render(&list, width: surface.bounds.width, height: surface.bounds.height)
            var adjustment = list.hits.first { $0.keyboardID == "slider:stat.density.bins" }!
            adjustment.value = "19"
            adjustment.slider = adjustment.slider?.setting(19)
            let blank = surface.convert(
                NSPoint(x: surface.bounds.width - 40, y: surface.bounds.height - 80), to: nil)
            window.sendEvent(GalleryWheel(window, blank, 8))
            _ = surface.perform(adjustment)
            surface.draw()
            var adjusted = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
            controller.render(&adjusted, width: surface.bounds.width, height: surface.bounds.height)
            precondition(
                adjusted.hits.first { $0.keyboardID == "slider:stat.density.bins" }?.slider?.value
                    == 19, "Pending scroll must preserve the accessibility adjustment payload")
            print("Post-scroll accessibility slider adjustment passed.")
        }
    }
    static func run(_ controller: UILibraryWindow) async throws {
        let window = controller.window as! PointerScrollWindow, surface = controller.surface
        func frame() -> DisplayList {
            surface.draw()
            var list = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
            controller.render(&list, width: surface.bounds.width, height: surface.bounds.height)
            return list
        }
        func jump(_ card: Int) {
            GalleryCheckSupport.jump(controller, card: card, width: 920, frame: frame)
        }
        func hit(_ id: String) -> HitRegion { frame().hits.first { $0.value == id }! }
        func wheel(_ point: NSPoint, _ amount: CGFloat) {
            window.sendEvent(GalleryWheel(window, surface.convert(point, to: nil), amount))
            _ = frame()
        }
        controller.showWindow(nil)
        for _ in 0..<200 where window.alphaValue != 1 {
            try await Task.sleep(for: .milliseconds(10))
        }
        jump(89)
        let trace = hit("trace.waterfall.row.orc").rect
        let tracePoint = NSPoint(x: trace.x + trace.width / 2, y: trace.y + trace.height / 2)
        wheel(tracePoint, 60)
        precondition(
            abs(hit("trace.waterfall.row.orc").rect.y - (trace.y - 60)) < 0.01,
            "The whole wheel delta must move the gallery when the pointer is on a trace row")
        wheel(tracePoint, -60)
        precondition(abs(hit("trace.waterfall.row.orc").rect.y - trace.y) < 0.01)
        // This short tree has no inner overflow. Hovering its rows must never trap the page.
        jump(65)
        let tree = hit("hierarchy.files").rect
        wheel(NSPoint(x: tree.x + 100, y: tree.y + 50), 60)
        precondition(abs(hit("hierarchy.files").rect.y - (tree.y - 60)) < 0.01)
        let moved = hit("hierarchy.files").rect
        wheel(NSPoint(x: moved.x + 100, y: moved.y + 50), -60)
        precondition(abs(hit("hierarchy.files").rect.y - tree.y) < 0.01)
        // Native single-line text editors route through the actual window hit test.
        jump(30)
        let cell = surface.subviews.compactMap { $0 as? NativeCodeCell }.first!
        precondition(!cell.isHidden)
        window.makeFirstResponder(cell)
        let before = cell.frame.minY, point = cell.convert(NSPoint(x: 10, y: 12), to: surface)
        var routed: NSView?
        window.onScrollRoute = { _, view in routed = view }
        wheel(point, 40)
        precondition(routed === surface && abs(cell.frame.minY - (before - 40)) < 0.01)
        precondition(
            window.firstResponder === cell,
            "Scrolling a still-visible code cell must preserve editing focus")
        // A long native textarea keeps scrolling until its end, then releases the page.
        jump(6)
        let scroll = surface.subviews.compactMap { $0 as? NSScrollView }.first {
            ($0.documentView as? NSTextView)?.accessibilityLabel() == "Objective"
        }!
        let editor = scroll.documentView as! NSTextView
        editor.string = Array(repeating: "A line of native editor content.", count: 100).joined(
            separator: "\n")
        editor.sizeToFit()
        scroll.contentView.scroll(to: .zero)
        let inside = scroll.convert(NSPoint(x: 40, y: 30), to: surface), fieldY = scroll.frame.minY
        let native = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -20, wheel2: 0,
            wheel3: 0)!
        scroll.scrollWheel(with: NSEvent(cgEvent: native)!)
        precondition(scroll.contentView.bounds.minY > 0)
        precondition(scroll.frame.minY == fieldY)
        let bottom = max(0, editor.frame.maxY - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
        wheel(inside, 40)
        precondition(routed === surface && abs(scroll.frame.minY - (fieldY - 40)) < 0.01)
        window.onScrollRoute = nil
        print(
            "Gallery wheel chaining passed: short-tree page scrolling in both directions, native code-field hit testing/focus, overflowing textarea retention and page release at its edge."
        )
    }
}
