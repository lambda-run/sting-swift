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
        if visible(network), state.networkStress != nil, networkStressWindow?.drivesPhysics != true {
            if advanceNetworkPhysics(in: network, at: now, reducedMotion: reduced) {
                animateContinuously()
            }
            networkTime = nil
        } else if visible(network), state.networkStress == nil {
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
    func handleGraph(_ value: String, fromPopout: Bool = false) {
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
            let sizes = UILibraryNetworkStress.sizes
            let index = state.networkStress.flatMap { sizes.firstIndex(of: $0.count) }
            switch value {
            case "graphs.network.shuffle":
                if state.networkStress != nil {
                    state.networkStress?.shuffle(seed: UInt64.random(in: 1...UInt64.max))
                }
                else { state.network.shuffle() }
            case "graphs.network.larger":
                let next = (index ?? -1) + 1
                if sizes.indices.contains(next) { runNetworkStress(from: next) }
            case "graphs.network.smaller":
                if let index, index > 0 { runNetworkStress(from: index - 1) }
                else if index != nil, !fromPopout { resetNetworkStress() }
            case "graphs.network.stress":
                if state.networkStressRunning { stopNetworkStress() }
                else { runNetworkStress(from: 0, ramp: true) }
            case "graphs.network.fit":
                state.networkStress?.fit()
            case "graphs.network.reset":
                if fromPopout {
                    stopNetworkStress()
                    networkPhysics.reset()
                    state.networkStress = .init(count: sizes[0])
                } else {
                    resetNetworkStress()
                }
            case "graphs.network.popout":
                if state.networkStress == nil { runNetworkStress(from: 0) }
                openNetworkStressWindow()
            default:
                if value.hasPrefix("graphs.network.node.") {
                    state.network.select(String(value.dropFirst("graphs.network.node.".count)))
                }
            }
            networkStressWindow?.surface.needsDisplay = true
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
        if !fromPopout { window?.makeFirstResponder(surface) }
        invalidate()
    }

    func stopNetworkStress() {
        networkStressTask?.cancel()
        networkStressTask = nil
        state.networkStressRunning = false
        networkStressWindow?.surface.needsDisplay = true
    }

    private func resetNetworkStress() {
        stopNetworkStress()
        state.networkStress = nil
        networkPhysics.reset()
        networkStressWindow?.close()
        state.network = .example()
        networkTime = nil
    }

    private func runNetworkStress(from start: Int, ramp: Bool = false) {
        let sizes = UILibraryNetworkStress.sizes
        stopNetworkStress()
        setNetworkStressCount(sizes[start])
        guard ramp else { return }
        state.networkStressRunning = true
        networkStressTask = Task { [weak self] in
            for count in sizes.dropFirst(start + 1) {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, !Task.isCancelled, !closed else { return }
                setNetworkStressCount(count)
                if count == UILibraryNetworkStress.maximum { stopNetworkStress() }
                invalidate()
            }
        }
    }

    private func setNetworkStressCount(_ count: Int) {
        if state.networkStress == nil { state.networkStress = .init(count: count) }
        else { state.networkStress?.resize(to: count) }
        networkStressWindow?.surface.needsDisplay = true
    }

    func advanceNetworkPhysics(in body: Rect, secondary: Rect? = nil, at time: Double, reducedMotion: Bool) -> Bool {
        guard state.networkStress != nil else { return false }
        return networkPhysics.advance(&state.networkStress!, in: body, secondary: secondary, at: time,
            reducedMotion: reducedMotion) { [weak self] in
            guard let self, !closed else { return }
            if let popout = networkStressWindow, popout.drivesPhysics {
                popout.surface.needsDisplay = true
            }
            let inline = UILibrary.graphBody(72, width: surface.bounds.width, scroll: offset)
            if window?.isVisible == true, window?.isMiniaturized == false,
                !state.drawerOpen, !drawerPresented, inline.y + inline.height > UILibrary.contentTop - 8,
                inline.y < surface.bounds.height
            {
                surface.needsDisplay = true
            }
        }
    }

    func zoomNetwork(by factor: Double, at point: CGPoint) -> Bool {
        let body = UILibrary.graphBody(72, width: surface.bounds.width, scroll: offset)
        guard state.networkStress != nil, !state.drawerOpen, !drawerPresented,
            point.y >= UILibrary.contentTop - 8, body.contains(point.x, point.y)
        else { return false }
        state.networkStress?.zoom(by: factor, x: point.x, y: point.y, in: body)
        state.focusedValue = "graphs.network"
        networkStressWindow?.surface.needsDisplay = true
        invalidate()
        return true
    }

    func beginGraphPointer(at point: CGPoint) -> Bool {
        guard point.y >= UILibrary.contentTop - 8 else { return false }
        let network = UILibrary.graphBody(72, width: surface.bounds.width, scroll: offset)
        let flow = UILibrary.graphBody(73, width: surface.bounds.width, scroll: offset)
        if network.contains(point.x, point.y) {
            state.focusedValue = "graphs.network"
            window?.makeFirstResponder(surface)
            if state.networkStress != nil {
                state.networkStress?.beginNodeDrag(x: point.x, y: point.y, in: network,
                    group: NSEvent.modifierFlags.contains(.shift))
                graphCapture = .stress(origin: point, previous: point)
            } else if let id = state.network.hit(x: point.x, y: point.y, in: network),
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
        case .stress(let origin, let previous):
            guard previous != origin || hypot(point.x - origin.x, point.y - origin.y) > 3 else { return true }
            let body = UILibrary.graphBody(72, width: surface.bounds.width, scroll: offset)
            if state.networkStress?.isDraggingNode == true {
                state.networkStress?.dragNode(x: point.x, y: point.y, in: body)
            } else {
                state.networkStress?.pan(dx: point.x - previous.x, dy: point.y - previous.y, in: body)
            }
            graphCapture = .stress(origin: origin, previous: point)
            networkStressWindow?.surface.needsDisplay = true
            surface.needsDisplay = true
            return true
        case .flow: state.processFlow.drag(to: UIStatePoint(point.x, point.y))
        }
        invalidate()
        return true
    }
    func endNetworkPointer(at point: CGPoint) {
        guard case .stress(let origin, let previous) = graphCapture, previous == origin else { return }
        let body = UILibrary.graphBody(72, width: surface.bounds.width, scroll: offset)
        guard hypot(point.x - origin.x, point.y - origin.y) <= 3 else { return }
        state.networkStress?.inspect(x: point.x, y: point.y, in: body)
        networkStressWindow?.surface.needsDisplay = true
    }
    func cancelGraphCapture() {
        if case .stress = graphCapture { state.networkStress?.endNodeDrag() }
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
            if let stress = state.networkStress {
                let body = UILibrary.graphBody(72, width: surface.bounds.width, scroll: offset)
                switch event.keyCode {
                case 53: state.networkStress?.select(nil)
                case 115: state.networkStress?.select(0, revealIn: body)
                case 119: state.networkStress?.select(stress.count - 1, revealIn: body)
                case 24, 27:
                    state.networkStress?.zoom(by: event.keyCode == 24 ? 1.4 : 1 / 1.4,
                        x: body.x + body.width / 2, y: body.y + body.height / 2, in: body)
                default:
                    guard let direction = keys[event.keyCode] else { return false }
                    let next = (stress.selected ?? (direction > 0 ? -1 : stress.count)) + direction
                    state.networkStress?.select(min(stress.count - 1, max(0, next)), revealIn: body)
                }
                networkStressWindow?.surface.needsDisplay = true
                invalidate()
                return true
            }
            if event.keyCode == 53 {
                state.network.select(nil)
                state.network.hover(nil)
                invalidate()
                return true
            }
            let id: String?
            if event.keyCode == 115 {
                id = state.network.nodes.first?.id
            } else if event.keyCode == 119 {
                id = state.network.nodes.last?.id
            } else if let direction = keys[event.keyCode] {
                let nodes = state.network.nodes
                if let index = nodes.firstIndex(where: { $0.id == state.network.selectedID }) {
                    id = nodes[min(nodes.count - 1, max(0, index + direction))].id
                } else {
                    id = nodes.first?.id
                }
            } else {
                return false
            }
            state.network.select(id)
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
