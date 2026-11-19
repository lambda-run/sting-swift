import StingAppKit
import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Native event boundary for the shared Gantt and pipeline owners. This object
/// installs no monitors or timers; the catalog supplies genuine local events.
@MainActor final class UILibraryDiagramHost {
    struct Hooks {
        var clock: () -> Double
        var read: () -> UILibraryDiagramPortsState
        var write: (UILibraryDiagramPortsState) -> Void
        var focusedID: () -> String?
        var focusCanvas: (String) -> Void
        var reveal: (OneShotUI.Rect) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
    }
    private let hooks: Hooks
    private var bodies: [Int: OneShotUI.Rect] = [:]
    private var viewport = OneShotUI.Rect(0, 0, 0, 0)
    private var available = false
    private var ganttCapture = false
    private var speedDrag = UISliderDrag()
    private var lastFocus: String?
    private var tooltipTask: String?
    private var tooltipPoint: CGPoint?
    init(hooks: Hooks) { self.hooks = hooks }

    func synchronize(
        bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, available: Bool, at now: Double
    ) {
        self.bodies = bodies
        self.viewport = viewport
        self.available = available
        if !available { speedDrag.end() }
        var state = hooks.read()
        let effects = state.gantt.perform(at: now) { _ in }
        if !effects.isEmpty {
            hooks.write(state)
            consume(effects)
        }
        if !available {
            lastFocus = nil
        } else if hooks.focusedID() != lastFocus {
            lastFocus = hooks.focusedID()
            focus(lastFocus, at: now)
        }
    }
    private func consume(_ effects: [UIGantt.Effect]) {
        for effect in effects {
            switch effect {
            case .capturePointer(let captured): ganttCapture = captured
            case .focus(let control): hooks.focusCanvas(hooks.read().gantt.model.id(for: control))
            case .announcement(let text): hooks.announce(text)
            // A UI haptic is optional; no synthetic input or global service is
            // needed for the gallery's pointer-capture contract.
            default: break
            }
        }
    }
    private func commit(_ state: UILibraryDiagramPortsState, effects: [UIGantt.Effect] = []) {
        hooks.write(state)
        consume(effects)
        hooks.invalidate()
    }
    func activate(_ hit: HitRegion) -> Bool {
        guard available else { return false }
        let id = hit.keyboardID ?? hit.value, now = hooks.clock()
        var state = hooks.read()
        if let control = state.gantt.model.control(for: id) {
            var accepted = false
            let effects = state.gantt.perform(at: now) { model in
                if Double(hit.value) != nil, let slider = hit.slider,
                    case .task(let task) = control, let slot = model.schedule[task]
                {
                    _ = model.moveTo(task, start: slider.value, duration: slot.duration, at: now)
                    model.focus(task, at: now)
                    accepted = true
                } else {
                    accepted = model.activate(control, at: now)
                }
            }
            guard accepted else { return false }
            hooks.focusCanvas(state.gantt.model.id(for: control))
            commit(state, effects: effects)
            revealGantt(control, in: state)
            return true
        }
        if id == UILibraryDataFlowState.id + ".speed", Double(hit.value) != nil,
            let slider = hit.slider
        {
            _ = state.dataFlow.setSpeed(slider.value, at: now)
            hooks.focusCanvas(id)
            commit(state)
            return true
        }
        if state.dataFlow.activate(hit.value, at: now) {
            hooks.focusCanvas(hit.value)
            commit(state)
            if let body = bodies[125], let rect = state.dataFlow.nodeRect(hit.value, in: body) {
                hooks.reveal(rect)
            }
            return true
        }
        return false
    }
    func focus(_ id: String?, at now: Double) {
        guard available else { return }
        var state = hooks.read()
        let control = id.flatMap { state.gantt.model.control(for: $0) }
        let effects = state.gantt.perform(at: now) { model in
            if case .task(let task)? = control {
                model.focus(task, at: now)
            } else if model.focusedID != nil {
                model.focus(nil, at: now)
            }
        }
        state.dataFlow.focus(id, at: now)
        hooks.write(state)
        consume(effects)
        if let control { revealGantt(control, in: state) }
        if let id, let body = bodies[125], let rect = state.dataFlow.nodeRect(id, in: body) {
            hooks.reveal(rect)
        }
    }
    private func revealGantt(_ control: UIGantt.Control, in state: UILibraryDiagramPortsState) {
        guard let body = bodies[124],
            let layout = state.gantt.model.layout(in: state.gantt.chartBounds(in: body)),
            let rect = layout.controls[control]
        else { return }
        hooks.reveal(rect)
    }
    /// The window calls this before other Escape handlers, then can contain an
    /// already-cleared Escape instead of applying its default window-close.
    @discardableResult func dismissTracesOnEscape(_ event: NSEvent) -> Bool {
        guard available, event.type == .keyDown, event.keyCode == 53,
            !Self.modifiers(event).reservesNavigation
        else { return false }
        let now = hooks.clock()
        var state = hooks.read()
        let traced = state.gantt.model.activeTaskID != nil || state.dataFlow.model.highlight != nil
        if traced {
            let effects = state.gantt.perform(at: now) { $0.outside(at: now) }
            state.dataFlow.dismissTrace(at: now)
            commit(state, effects: effects)
        }
        return traced
    }
    func key(_ event: NSEvent) -> Bool {
        guard available, event.type == .keyDown else { return false }
        let modifiers = Self.modifiers(event)
        guard !modifiers.reservesNavigation else { return false }
        let now = hooks.clock()
        var state = hooks.read()
        if event.keyCode == 53 {
            _ = dismissTracesOnEscape(event)
            // Source useOutside clears hover without preventing the event;
            // another open overlay may still need to process the same Escape.
            return false
        }
        guard let id = hooks.focusedID() else { return false }
        if let control = state.gantt.model.control(for: id) {
            if case .task(let task) = control, [123, 124].contains(event.keyCode) {
                let effects = state.gantt.perform(at: now) {
                    _ =
                        ($0.key(
                            event.keyCode == 123 ? .left : .right, task: task,
                            shift: modifiers.contains(.shift), at: now))
                }
                commit(state, effects: effects)
                revealGantt(control, in: state)
                return true
            }
            if [36, 76, 49].contains(event.keyCode) {
                return activate(HitRegion(.init(0, 0, 0, 0), .choose, id))
            }
        }
        let keys: [UInt16: UIDataFlow.Key] = [
            123: .left, 124: .right, 126: .up, 125: .down, 115: .home, 119: .end, 116: .pageUp,
            121: .pageDown, 36: .enter, 76: .enter, 49: .space, 53: .escape,
        ]
        if let key = keys[event.keyCode],
            state.dataFlow.key(key, from: id, at: now, modifiers: modifiers)
        {
            commit(state)
            return true
        }
        return false
    }
    /// Capture-phase cleanup also runs for clicks on genuine native subviews,
    /// which never enter the canvas's mouseDown dispatcher.
    func pointerDown(_ hit: HitRegion?) {
        guard available else { return }
        let now = hooks.clock()
        var state = hooks.read()
        let control = hit.flatMap { state.gantt.model.control(for: $0.value) }
        let ownBar: Bool
        switch control {
        case .task?, .resize?: ownBar = true
        default: ownBar = false
        }
        let ownNode =
            hit.flatMap { state.dataFlow.model.node(for: $0.value, id: UILibraryDataFlowState.id) }
            != nil
        let clearGantt = !ownBar && !ganttCapture && state.gantt.model.activeTaskID != nil
        let clearFlow = !ownNode && state.dataFlow.model.highlight != nil
        guard clearGantt || clearFlow else { return }
        let effects = clearGantt ? state.gantt.perform(at: now) { $0.outside(at: now) } : []
        if clearFlow { state.dataFlow.dismissTrace(at: now) }
        commit(state, effects: effects)
    }
    func mouseDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool {
        guard available, event.type == .leftMouseDown else { return false }
        pointerDown(hit)
        guard let hit else { return false }
        let now = hooks.clock()
        var state = hooks.read()
        if let control = state.gantt.model.control(for: hit.value) {
            let task: String, mode: UIGantt.DragMode
            switch control {
            case .task(let id):
                task = id
                mode = .move
            case .resize(let id):
                task = id
                mode = .size
            default: return false
            }
            let effects = state.gantt.perform(at: now) { model in
                // The pointer already hit a visible bar. Keyboard reveal here
                // would move a long/clipped bar away from its pressed grip.
                if model.focusedID != nil { model.focus(nil, at: now) }
                model.hover(task, showTooltip: false, at: now)
                _ = model.pointerDown(
                    task: task, mode: mode, x: point.x, y: point.y, button: event.buttonNumber,
                    at: now)
            }
            let id = state.gantt.model.id(for: .task(task))
            lastFocus = id
            hooks.focusCanvas(id)
            commit(state, effects: effects)
            return true
        }
        if hit.value == UILibraryDataFlowState.id + ".speed", let body = bodies[125],
            let geometry = state.dataFlow.layout(in: body)
        {
            speedDrag.begin(
                id: hit.value, layout: UISliderLayout(in: geometry.speed), x: point.x,
                value: state.dataFlow.model.sliderValue)
            hooks.focusCanvas(hit.value)
            drag(event, at: point)
            return true
        }
        return false
    }
    @discardableResult func drag(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard available else { return false }
        let now = hooks.clock()
        var state = hooks.read()
        if ganttCapture {
            let effects = state.gantt.perform(at: now) {
                $0.pointerMove(
                    x: point.x, y: point.y, option: event.modifierFlags.contains(.option), at: now)
            }
            commit(state, effects: effects)
            return true
        }
        if speedDrag.id != nil, let body = bodies[125],
            let geometry = state.dataFlow.layout(in: body)
        {
            let value = speedDrag.value(
                at: point.x, layout: UISliderLayout(in: geometry.speed),
                configuration: state.dataFlow.model.sliderValue)
            _ = state.dataFlow.setSpeed(value, at: now)
            commit(state)
            return true
        }
        return false
    }
    func end(at point: CGPoint) {
        speedDrag.end()
        guard ganttCapture else { return }
        let now = hooks.clock()
        var state = hooks.read()
        let effects = state.gantt.perform(at: now) { $0.pointerUp(x: point.x, y: point.y, at: now) }
        commit(state, effects: effects)
    }
    func hover(_ hit: HitRegion?, at point: CGPoint?) {
        guard available else { return }
        let now = hooks.clock()
        var state = hooks.read()
        let control = hit.flatMap { state.gantt.model.control(for: $0.value) }
        let task: String?
        switch control {
        case .task(let id)?, .resize(let id)?: task = id
        default: task = nil
        }
        let followsPointer =
            task != nil && !ganttCapture && (task != tooltipTask || point != tooltipPoint)
        let effects = state.gantt.perform(at: now) { model in
            if let point, let task {
                model.hover(task, x: point.x, y: point.y, at: now)
            } else if model.activeTaskID != nil {
                model.hover(nil, at: now)
            }
        }
        state.dataFlow.hover(hit?.value, at: now)
        tooltipTask = task
        tooltipPoint = point
        // The canvas only repaints ordinary hover when the hit ID changes.
        // A moving tooltip also needs a scheduled paint within the same bar.
        hooks.write(state)
        consume(effects)
        if followsPointer { hooks.invalidate() }
    }
    func scroll(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard available, event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        let horizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        guard horizontal || event.modifierFlags.contains(.shift) else { return false }
        let delta =
            -Double(horizontal ? event.scrollingDeltaX : event.scrollingDeltaY)
            * (event.hasPreciseScrollingDeltas ? 1 : 20)
        var state = hooks.read()
        var changed = false, routed = false
        if let body = bodies[124],
            let geometry = state.gantt.model.layout(in: state.gantt.chartBounds(in: body)),
            geometry.chart.contains(point.x, point.y)
        {
            routed = true
            let old = state.gantt.model.horizontalScroll
            _ = state.gantt.perform(at: hooks.clock()) { _ = ($0.scroll(by: delta)) }
            changed = state.gantt.model.horizontalScroll != old
        } else if let body = bodies[125], let geometry = state.dataFlow.layout(in: body),
            geometry.diagram.contains(point.x, point.y)
        {
            routed = true
            let old = state.dataFlow.model.scrollOffset
            _ = state.dataFlow.scroll(by: delta)
            changed = state.dataFlow.model.scrollOffset != old
        }
        if changed { commit(state) }
        // Both source scrollers contain horizontal overscroll. A horizontal
        // remainder must never become vertical movement of the gallery.
        return routed
    }
    func cancel(at now: Double) {
        speedDrag.end()
        var state = hooks.read()
        let effects = state.gantt.perform(at: now) {
            $0.cancelPointer(at: now)
            $0.outside(at: now)
        }
        state.dataFlow.dismissTrace(at: now)
        hooks.write(state)
        consume(effects)
    }
    private static func modifiers(_ event: NSEvent) -> UICompositeModifiers {
        var result: UICompositeModifiers = []
        if event.modifierFlags.contains(.command) { result.insert(.command) }
        if event.modifierFlags.contains(.control) { result.insert(.control) }
        if event.modifierFlags.contains(.option) { result.insert(.option) }
        if event.modifierFlags.contains(.shift) { result.insert(.shift) }
        return result
    }
}
