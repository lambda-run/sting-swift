import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func suspendAgentClocks() {
        agentLogicalTask?.cancel()
        agentLogicalTask = nil
        agentLastHostTime = nil
        subscriptionNextAuto = nil
        state.agents.transit.synchronize()
        state.agents.trace.advance(at: ProcessInfo.processInfo.systemUptime, visible: false)
    }
    func advanceAgents(width: Double, height: Double, at now: Double) {
        func visible(_ r: Rect) -> Bool {
            !closed && window?.isVisible == true
                && window?.occlusionState.contains(.visible) == true
                && window?.isMiniaturized == false && !NSApp.isHidden && !state.drawerOpen
                && !drawerPresented
                && r.y + r.height > UILibrary.contentTop - 8 && r.y < height
        }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let transitVisible = visible(UILibrary.card(88, width: width, scroll: offset))
        let traceVisible = visible(UILibrary.traceBody(width: width, scroll: offset))
        let subscriptionVisible = visible(UILibrary.card(90, width: width, scroll: offset))
        if transitVisible {
            state.agents.startupElapsed +=
                agentLastHostTime.map { min(0.25, max(0, now - $0)) } ?? 0
            agentLastHostTime = now
            if state.agents.startupStage == 0, state.agents.startupElapsed >= 0.4 {
                state.agents.transit.fire(.feature)
                state.agents.startupStage = 1
            }
            if state.agents.startupStage == 1, state.agents.startupElapsed >= 2 {
                state.agents.transit.fire(.purchase)
                state.agents.startupStage = 2
            }
        } else {
            agentLastHostTime = nil
        }
        state.agents.transit.advance(hostTime: now, visible: transitVisible)
        if traceVisible, !state.agents.traceSeen {
            state.agents.trace.replay(at: now, reducedMotion: reduced)
            state.agents.traceSeen = true
        }
        state.agents.trace.advance(at: now, visible: traceVisible, reducedMotion: reduced)
        if subscriptionVisible, state.subscriptionAuto {
            if subscriptionNextAuto == nil { subscriptionNextAuto = now + 1.6 }
            if let next = subscriptionNextAuto, now >= next,
                !UISubscriptionDiagram.isTransitioning(
                    state.subscription, at: now, reducedMotion: reduced)
            {
                subscriptionSeed =
                    subscriptionSeed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let unit = Double(subscriptionSeed >> 11) / Double(UInt64(1) << 53)
                if let event = UISubscriptionDiagram.weightedEvent(
                    state.subscription, unitRandom: unit)
                {
                    _ = state.subscription.send(event, at: now)
                } else {
                    state.subscription.reset(at: now)
                }
                subscriptionNextAuto = now + 1.6
            }
        } else {
            subscriptionNextAuto = nil
        }
        if !reduced,
            (transitVisible && state.agents.transit.isAnimating)
                || (traceVisible && state.agents.trace.isAnimating)
                || (subscriptionVisible
                    && UISubscriptionDiagram.isAnimating(state.subscription, at: now))
        {
            animateContinuously()
        }
        let logical =
            (reduced
                && ((transitVisible && state.agents.transit.isAnimating)
                    || (traceVisible && state.agents.trace.isAnimating)))
            || (subscriptionVisible && state.subscriptionAuto)
            || (transitVisible && state.agents.startupStage < 2)
        if logical, agentLogicalTask == nil {
            agentLogicalTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { break }
                    guard let self, !self.closed else { break }
                    self.invalidate()
                }
            }
        } else if !logical {
            agentLogicalTask?.cancel()
            agentLogicalTask = nil
        }
    }
    func handleAgents(_ value: String) {
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if value.hasPrefix("agent.transit") {
            switch value {
            case "agent.transit.pause": state.agents.transit.paused.toggle()
            case "agent.transit.step": state.agents.transit.step()
            case "agent.transit.reset":
                state.agents.transit.reset()
                state.agents.startupElapsed = 0
                state.agents.startupStage = 0
                state.agents.selectedJob = nil
                state.agents.selectedStation = nil
                state.agents.selectedLine = nil
                agentLastHostTime = nil
            case "agent.transit.hitl": state.agents.transit.setHitl(!state.agents.transit.hitl)
            default:
                if value.hasPrefix("agent.transit.fire."),
                    let workflow = UITransitSimulation.Workflow(
                        rawValue: String(value.dropFirst("agent.transit.fire.".count)))
                {
                    state.agents.transit.fire(workflow)
                } else if value.hasPrefix("agent.transit.approve."),
                    let id = Int(value.dropFirst("agent.transit.approve.".count))
                {
                    _ = state.agents.transit.resolve(tokenID: id, decision: .approve)
                } else if value.hasPrefix("agent.transit.reject."),
                    let id = Int(value.dropFirst("agent.transit.reject.".count))
                {
                    _ = state.agents.transit.resolve(tokenID: id, decision: .reject)
                } else if value.hasPrefix("agent.transit.station.") {
                    state.agents.selectedStation = String(
                        value.dropFirst("agent.transit.station.".count))
                    state.focusedValue = "agent.transit"
                } else if value.hasPrefix("agent.transit.line.") {
                    let line = String(value.dropFirst("agent.transit.line.".count))
                    state.agents.selectedLine = state.agents.selectedLine == line ? nil : line
                    state.agents.selectedJob = nil
                } else if value.hasPrefix("agent.transit.job."),
                    let job = Int(value.dropFirst("agent.transit.job.".count))
                {
                    state.agents.selectedJob = state.agents.selectedJob == job ? nil : job
                    state.focusedValue = "agent.transit.jobs"
                }
            }
            if !value.hasPrefix("agent.transit.station."), !value.hasPrefix("agent.transit.job.") {
                state.focusedValue = value
            }
        } else if value.hasPrefix("trace.waterfall") {
            switch value {
            case "trace.waterfall.play":
                if state.agents.trace.finished {
                    state.agents.trace.replay(at: now, reducedMotion: reduced)
                } else if state.agents.trace.playing {
                    state.agents.trace.pause(at: now)
                } else {
                    state.agents.trace.resume(at: now)
                }
                state.agents.traceSeen = true
            case "trace.waterfall.reset":
                state.agents.trace.reset(at: now)
                state.agents.traceSeen = true
            case "trace.waterfall.failure":
                state.agents.traceFailure.toggle()
                state.agents.trace = .example(failure: state.agents.traceFailure)
                state.agents.trace.replay(at: now, reducedMotion: reduced)
                state.agents.traceSeen = true
            default:
                if value.hasPrefix("trace.waterfall.speed."),
                    let speed = Double(value.dropFirst("trace.waterfall.speed.".count))
                {
                    state.agents.trace.speed = speed
                } else if value.hasPrefix("trace.waterfall.toggle.") {
                    _ = state.agents.trace.toggle(
                        String(value.dropFirst("trace.waterfall.toggle.".count)))
                } else if value.hasPrefix("trace.waterfall.row.") {
                    state.agents.trace.select(String(value.dropFirst("trace.waterfall.row.".count)))
                } else if value.hasPrefix("trace.waterfall.event.") {
                    state.agents.trace.selectAnnotation(
                        String(value.dropFirst("trace.waterfall.event.".count)))
                }
            }
            state.focusedValue =
                value.hasPrefix("trace.waterfall.row.")
                    || value.hasPrefix("trace.waterfall.toggle.")
                ? "trace.waterfall.rows"
                : (value.hasPrefix("trace.waterfall.event.") ? "trace.waterfall.events" : value)
        }
        state.hoveredValue = nil
        window?.makeFirstResponder(surface)
        invalidate()
    }
    func handleSubscription(_ value: String) {
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if value == "subscription.reset" {
            state.subscription.reset(at: now)
            subscriptionNextAuto = nil
        } else if value == "subscription.auto" {
            state.subscriptionAuto.toggle()
            subscriptionNextAuto = nil
        } else if value.hasPrefix("subscription.event."),
            !UISubscriptionDiagram.isTransitioning(
                state.subscription, at: now, reducedMotion: reduced)
        {
            _ = state.subscription.send(
                String(value.dropFirst("subscription.event.".count)), at: now)
        }
        state.focusedValue = value
        window?.makeFirstResponder(surface)
        invalidate()
    }
    func navigateAgents(_ event: NSEvent) -> Bool {
        guard let focus = state.focusedValue,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        if focus == "agent.transit" || focus == "agent.transit.jobs" {
            if event.keyCode == 53 {
                state.agents.selectedStation = nil
                state.agents.selectedJob = nil
                state.agents.selectedLine = nil
                state.hoveredValue = nil
                invalidate()
                return true
            }
            let keys: [UInt16: UIChartKey] = [
                123: .previous, 124: .next, 125: .down, 126: .up, 115: .home, 119: .end,
            ]
            guard let key = keys[event.keyCode] else { return false }
            if focus.hasSuffix("jobs") {
                let ids = Array(state.agents.transit.jobs.prefix(6)).map(\.id)
                let selected = state.agents.selectedJob.flatMap { ids.firstIndex(of: $0) }
                state.agents.selectedJob = UIChartNavigation.index(
                    selected, count: ids.count, key: key
                ).map { ids[$0] }
            } else {
                let ids = UIAgentTransitMap.stations.map(\.id) + UIAgentTransitMap.hubs.map(\.id)
                let selected = state.agents.selectedStation.flatMap { ids.firstIndex(of: $0) }
                state.agents.selectedStation = UIChartNavigation.index(
                    selected, count: ids.count, key: key
                ).map {
                    ids[$0]
                }
                if let id = state.agents.selectedStation,
                    let point = UIAgentTransitMap.stations.first(where: { $0.id == id })?.point
                        ?? UIAgentTransitMap.hubs.first(where: { $0.id == id })?.point
                {
                    let body = UILibrary.transitBody(width: surface.bounds.width, scroll: offset)
                    let layout = UIAgentTransitMap.layout(
                        in: body, horizontalOffset: state.agents.mapHorizontal)
                    let position = point.x / UIAgentTransitMap.width * layout.mapFrame.width
                    state.agents.mapHorizontal = min(
                        layout.maxHorizontalOffset,
                        max(
                            0, min(layout.horizontalOffset, position - 32),
                            position + 32 - layout.viewport.width))
                }
            }
            state.hoveredValue = nil
            invalidate()
            return true
        }
        guard focus.hasPrefix("trace.waterfall") else { return false }
        if event.keyCode == 53 {
            state.agents.trace.select(nil)
            state.agents.trace.selectAnnotation(nil)
            state.hoveredValue = nil
            invalidate()
            return true
        }
        let keys: [UInt16: UITraceKey] = [
            123: .left, 124: .right, 125: .down, 126: .up, 115: .home, 119: .end, 116: .pageUp,
            121: .pageDown,
            36: .activate, 49: .activate,
        ]
        guard let key = keys[event.keyCode] else { return false }
        if focus.hasPrefix("trace.waterfall.speed."),
            [123, 124, 125, 126, 115, 119].contains(event.keyCode),
            let speed = Double(focus.dropFirst("trace.waterfall.speed.".count))
        {
            let values = [0.5, 1.0, 1.2, 2.0, 4.0]
            let i = values.firstIndex(of: speed) ?? 2
            let next =
                event.keyCode == 115
                ? 0
                : (event.keyCode == 119
                    ? 4 : min(4, max(0, i + ([123, 126].contains(event.keyCode) ? -1 : 1))))
            handleAgents("trace.waterfall.speed." + ["0.5", "1", "1.2", "2", "4"][next])
            return true
        }
        guard
            focus == "trace.waterfall.rows" || focus == "trace.waterfall.events"
                || focus.hasPrefix("trace.waterfall.event.")
        else { return false }
        if focus == "trace.waterfall.events" || focus.hasPrefix("trace.waterfall.event.") {
            _ = state.agents.trace.moveAnnotation(key)
            state.focusedValue = "trace.waterfall.events"
            state.agents.traceHorizontal = state.agents.trace.revealSelectedHorizontal(
                in: UILibrary.traceBody(width: surface.bounds.width, scroll: offset),
                horizontal: state.agents.traceHorizontal)
        } else {
            let body = UILibrary.traceBody(width: surface.bounds.width, scroll: offset)
            let selected = state.agents.trace.move(key)
            state.agents.traceHorizontal = state.agents.trace.revealSelectedHorizontal(
                in: body, horizontal: state.agents.traceHorizontal)
            let geometry = state.agents.trace.layout(in: body, progress: traceCollapse)
            if let row = geometry.rows.first(where: {
                state.agents.trace.entries[$0.index].span.id == selected
            }) {
                let top = UILibrary.contentTop - 8
                let bottom = surface.bounds.height
                let delta = min(0, row.box.y - top) + max(0, row.box.y + row.height - bottom)
                if delta != 0 {
                    scroll(delta)
                    return true
                }
            }
        }
        state.hoveredValue = nil
        invalidate()
        return true
    }
    func scrollAgentsHorizontal(_ delta: Double, at point: CGPoint) -> Bool {
        guard !state.drawerOpen, !drawerPresented, point.y >= UILibrary.contentTop - 8 else {
            return false
        }
        let width = surface.bounds.width
        let map = UILibrary.transitBody(width: width, scroll: offset)
        let trace = UILibrary.traceBody(width: width, scroll: offset)
        let subscription = UILibrary.subscriptionBody(width: width, scroll: offset)
        if map.contains(point.x, point.y) {
            let layout = UIAgentTransitMap.layout(
                in: map, horizontalOffset: state.agents.mapHorizontal)
            state.agents.mapHorizontal = min(
                layout.maxHorizontalOffset, max(0, state.agents.mapHorizontal + delta))
        } else if trace.contains(point.x, point.y) {
            let layout = state.agents.trace.layout(
                in: trace, horizontal: state.agents.traceHorizontal)
            state.agents.traceHorizontal = min(
                layout.horizontalMaximum, max(0, state.agents.traceHorizontal + delta))
        } else if subscription.contains(point.x, point.y) {
            let layout = UISubscriptionDiagram.layout(
                in: subscription, horizontal: state.subscriptionHorizontal)
            state.subscriptionHorizontal = min(
                layout.maxHorizontal, max(0, state.subscriptionHorizontal + delta))
        } else {
            return false
        }
        invalidate()
        return true
    }
}
