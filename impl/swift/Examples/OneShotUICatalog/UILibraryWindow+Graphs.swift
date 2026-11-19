import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func advanceGraphs(width: Double, height: Double, at now: Double) {
        func visible(_ r: Rect) -> Bool {
            !closed && window?.isVisible == true && window?.isMiniaturized == false
                && !NSApp.isHidden
                && !state.drawerOpen && !drawerPresented
                && r.y + r.height > UILibrary.contentTop - 8 && r.y < height
        }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let network = UILibrary.graphBody(72, width: width, scroll: offset)
        let flow = UILibrary.graphBody(73, width: width, scroll: offset)
        let workflow = UILibrary.graphBody(74, width: width, scroll: offset)
        if visible(network) {
            state.network.resize(width: network.width, height: max(1, network.height - 28))
            _ = state.network.advance(
                delta: networkTime.map { min(0.05, max(0, now - $0)) } ?? 1.0 / 60,
                reducedMotion: reduced)
            networkTime = now
            if state.network.isAnimating { animateContinuously() }
        } else {
            networkTime = nil
        }
        state.processFlow.advance(at: now, reducedMotion: reduced)
        if visible(flow) {
            state.processFlow.prepare(in: flow)
            if state.processFlow.running { animateContinuously() }
        }
        let workflowNow = visible(workflow)
        if !workflowNow || !workflowVisible { state.workflow.synchronize(to: now) }
        if workflowNow {
            state.workflow.advance(to: now)
            if state.workflow.isRunning { animateContinuously() }
        }
        workflowVisible = workflowNow
        let logical =
            reduced
            && ((visible(flow) && state.processFlow.running)
                || (workflowNow && state.workflow.isRunning))
        if logical, graphLogicalTask == nil {
            graphLogicalTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { break }
                    guard let self, !self.closed else { break }
                    self.invalidate()
                }
            }
        } else if !logical {
            graphLogicalTask?.cancel()
            graphLogicalTask = nil
        }
    }
    func handleGraph(_ value: String) {
        let now = ProcessInfo.processInfo.systemUptime
        let flow = UILibrary.graphBody(73, width: surface.bounds.width, scroll: offset)
        if value.hasPrefix("graphs.sankey") {
            if value == "graphs.sankey.replay" {
                state.compactSeen["sankey"] = now
                state.sankeySelection = nil
                state.sankeyHover = nil
                state.focusedValue = value
            } else {
                state.sankeySelection = state.sankeySelection ?? .source(0)
                state.focusedValue = "graphs.sankey"
            }
        } else if value.hasPrefix("graphs.network") {
            if value == "graphs.network.shuffle" {
                state.network.shuffle()
            } else if value.hasPrefix("graphs.network.node.") {
                state.network.select(String(value.dropFirst("graphs.network.node.".count)))
            }
            state.focusedValue = "graphs.network"
        } else if value.hasPrefix("graphs.flow") {
            switch value {
            case "graphs.flow.run": _ = state.processFlow.run(at: now)
            case "graphs.flow.reset": state.processFlow.reset(at: now)
            case "graphs.flow.fit": state.processFlow.fit(in: flow)
            case "graphs.flow.zoomIn": _ = state.processFlow.key(.zoomIn, in: flow, at: now)
            case "graphs.flow.zoomOut": _ = state.processFlow.key(.zoomOut, in: flow, at: now)
            default:
                if value.hasPrefix("graphs.flow.node.") {
                    state.processFlow.select(String(value.dropFirst("graphs.flow.node.".count)))
                }
            }
            state.focusedValue = "graphs.flow.canvas"
        } else {
            switch value {
            case "graphs.workflow.enqueue":
                _ = state.workflow.enqueue()
                state.selectedWorkflowJob = state.workflow.jobs.last?.id
            case "graphs.workflow.pause": state.workflow.setPaused(!state.workflow.paused)
            case "graphs.workflow.step":
                let paused = state.workflow.paused
                state.workflow.setPaused(false)
                state.workflow.advance(by: 0.8)
                state.workflow.setPaused(paused)
                state.workflow.synchronize(to: now)
            case "graphs.workflow.approve": _ = state.workflow.resolveOldest(approved: true)
            case "graphs.workflow.reject": _ = state.workflow.resolveOldest(approved: false)
            case "graphs.workflow.reset":
                state.workflow.reset()
                state.selectedWorkflowJob = nil
            default:
                if value.hasPrefix("graphs.workflow.job.") {
                    state.selectedWorkflowJob = Int(value.dropFirst("graphs.workflow.job.".count))
                }
            }
            state.focusedValue = "graphs.workflow"
        }
        window?.makeFirstResponder(surface)
        invalidate()
    }
    func beginGraphPointer(at point: CGPoint) -> Bool {
        guard point.y >= UILibrary.contentTop - 8 else { return false }
        let network = UILibrary.graphBody(72, width: surface.bounds.width, scroll: offset)
        let flow = UILibrary.graphBody(73, width: surface.bounds.width, scroll: offset)
        if network.contains(point.x, point.y) {
            state.focusedValue = "graphs.network"
            window?.makeFirstResponder(surface)
            if let id = state.network.hit(x: point.x, y: point.y, in: network),
                state.network.beginDrag(id, x: point.x, y: point.y, in: network)
            {
                graphCapture = .network
            } else {
                state.network.select(nil)
            }
            invalidate()
            return true
        }
        if state.processFlow.beginDrag(at: UIStatePoint(point.x, point.y), in: flow) {
            graphCapture = .flow
            state.focusedValue = "graphs.flow.canvas"
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        return false
    }
    @discardableResult func dragGraphPointer(to point: CGPoint) -> Bool {
        guard let capture = graphCapture else { return false }
        switch capture {
        case .network:
            _ = state.network.drag(
                x: point.x, y: point.y,
                in: UILibrary.graphBody(72, width: surface.bounds.width, scroll: offset))
        case .flow: state.processFlow.drag(to: UIStatePoint(point.x, point.y))
        }
        invalidate()
        return true
    }
    func cancelGraphCapture() {
        state.network.endDrag()
        state.processFlow.endDrag()
        graphCapture = nil
    }
    func zoomProcess(by factor: Double, at point: CGPoint) -> Bool {
        let body = UILibrary.graphBody(73, width: surface.bounds.width, scroll: offset)
        guard !state.drawerOpen, !drawerPresented, point.y >= UILibrary.contentTop - 8,
            state.processFlow.canvasRect(in: body).contains(point.x, point.y)
        else { return false }
        cancelGraphCapture()
        listWheelPoint = nil
        state.processFlow.zoom(by: factor, at: UIStatePoint(point.x, point.y), in: body)
        state.focusedValue = "graphs.flow.canvas"
        invalidate()
        return true
    }
    func revealProcessSelection(in body: Rect) {
        guard let selected = state.processFlow.selected,
            let box = state.processFlow.screenBox(selected, in: body)
        else { return }
        let canvas = state.processFlow.canvasRect(in: body)
        let dx =
            box.width > canvas.width - 16
            ? canvas.x + canvas.width / 2 - box.x - box.width / 2
            : (box.x < canvas.x + 8
                ? canvas.x + 8 - box.x
                : (box.x + box.width > canvas.x + canvas.width - 8
                    ? canvas.x + canvas.width - 8 - box.x - box.width : 0))
        let dy =
            box.height > canvas.height - 16
            ? canvas.y + canvas.height / 2 - box.y - box.height / 2
            : (box.y < canvas.y + 8
                ? canvas.y + 8 - box.y
                : (box.y + box.height > canvas.y + canvas.height - 8
                    ? canvas.y + canvas.height - 8 - box.y - box.height : 0))
        state.processFlow.pan(dx: dx, dy: dy)
    }
    func navigateGraph(_ event: NSEvent) -> Bool {
        guard let focus = state.focusedValue else { return false }
        let flow = UILibrary.graphBody(73, width: surface.bounds.width, scroll: offset)
        let keys: [UInt16: Int] = [123: -1, 126: -1, 124: 1, 125: 1]
        if focus == "graphs.flow.canvas" {
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                return false
            }
            let map: [UInt16: UIProcessFlow.Key] = [
                123: .left, 124: .right, 125: .down, 126: .up, 115: .home, 119: .end, 33: .previous,
                30: .next,
                24: .zoomIn, 27: .zoomOut, 3: .fit, 15: .reset, 49: .run, 53: .escape,
            ]
            guard let key = map[event.keyCode] else { return false }
            _ = state.processFlow.key(key, in: flow, at: ProcessInfo.processInfo.systemUptime)
            revealProcessSelection(in: flow)
            invalidate()
            return true
        }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        if focus == "graphs.sankey" {
            if event.keyCode == 53 {
                state.sankeySelection = nil
                state.sankeyHover = nil
                invalidate()
                return true
            }
            let chartKeys: [UInt16: UIChartKey] = [
                123: .previous, 124: .next, 125: .down, 126: .up, 115: .home, 119: .end,
            ]
            guard let key = chartKeys[event.keyCode] else { return false }
            let choices = UILibrary.sankey.selections
            let selected = state.sankeySelection.flatMap { choices.firstIndex(of: $0) }
            if let index = UIChartNavigation.index(selected, count: choices.count, key: key) {
                state.sankeySelection = choices[index]
                state.sankeyHover = nil
            }
            invalidate()
            return true
        }
        if focus == "graphs.network" {
            if event.keyCode == 53 {
                state.network.select(nil)
                state.network.hover(nil)
                invalidate()
                return true
            }
            let ids = state.network.nodes.map(\.id)
            guard !ids.isEmpty else { return true }
            let current = state.network.selectedID.flatMap { ids.firstIndex(of: $0) }
            let index: Int
            if event.keyCode == 115 {
                index = 0
            } else if event.keyCode == 119 {
                index = ids.count - 1
            } else if let direction = keys[event.keyCode] {
                index = current.map { min(ids.count - 1, max(0, $0 + direction)) } ?? 0
            } else {
                return false
            }
            state.network.select(ids[index])
            state.network.hover(nil)
            invalidate()
            return true
        }
        if focus == "graphs.workflow" {
            if event.keyCode == 49 {
                handleGraph("graphs.workflow.enqueue")
                return true
            }
            if event.keyCode == 36 {
                handleGraph("graphs.workflow.approve")
                return true
            }
            if event.keyCode == 51 {
                handleGraph("graphs.workflow.reject")
                return true
            }
            if event.keyCode == 53 {
                state.selectedWorkflowJob = nil
                invalidate()
                return true
            }
            let ids = state.workflow.jobs.map(\.id)
            guard !ids.isEmpty else { return keys[event.keyCode] != nil }
            let current = state.selectedWorkflowJob.flatMap { ids.firstIndex(of: $0) }
            let index: Int
            if event.keyCode == 115 {
                index = 0
            } else if event.keyCode == 119 {
                index = ids.count - 1
            } else if let direction = keys[event.keyCode] {
                index = current.map { min(ids.count - 1, max(0, $0 + direction)) } ?? 0
            } else {
                return false
            }
            state.selectedWorkflowJob = ids[index]
            invalidate()
            return true
        }
        return false
    }
}
