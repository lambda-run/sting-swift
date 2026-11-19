import StingAppKit
import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Genuine native callback boundary for cards 139–141. The window owns event
/// delivery, actual responder changes and replay deadlines. No windows, monitors,
/// timers, tasks, application activation or synthetic input are created here.
@MainActor final class UILibraryMapRunHost {
    struct Hooks {
        var clock: () -> Double
        var read: () -> UILibraryMapRunPortsState
        var write: (UILibraryMapRunPortsState) -> Void
        var focusedID: () -> String?
        /// Return true only after the real canvas accepted first responder;
        /// assign the external focused ID after that acceptance.
        var focusCanvas: (String) -> Bool
        var reveal: (OneShotUI.Rect) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
    }
    private let hooks: Hooks
    private var bodies: [Int: OneShotUI.Rect] = [:]
    private var viewport = OneShotUI.Rect(0, 0, 0, 0)
    private var available = false, globeCapture = false, mapPress = false, consuming = false,
        focusing = false
    private var lastFocus: String?, requestedFocus: String?
    private var pendingEffects: [UILibraryMapRunPortsState.Effect] = []
    init(hooks: Hooks) { self.hooks = hooks }
    var isCapturing: Bool { globeCapture || mapPress }

    func synchronize(
        bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, available: Bool, at now: Double
    ) {
        self.bodies = bodies
        self.viewport = viewport
        self.available = available
        if !available {
            cancel(at: now)
            lastFocus = nil
            return
        }
        // Preparation belongs to the render owner. Drain its effects only after
        // publishing the drained value, before callbacks can reenter the window.
        var state = hooks.read()
        let effects = state.takeEffects()
        if !effects.isEmpty {
            hooks.write(state)
            consume(effects)
        }
        if hooks.focusedID() != lastFocus { _ = focus(hooks.focusedID(), at: now) }
    }
    private func rawHits(_ state: UILibraryMapRunPortsState) -> [HitRegion] {
        var list = DisplayList(width: max(0, viewport.width), height: max(0, viewport.height))
        for index in 139...141 {
            if let body = bodies[index] { state.draw(index, in: body, into: &list) }
        }
        return list.hits
    }
    private func known(_ value: String, in state: UILibraryMapRunPortsState) -> HitRegion? {
        rawHits(state).first { $0.value == value && $0.accessibilityEnabled != false }
    }
    private func owns(_ value: String) -> Bool {
        value.hasPrefix(UILibraryMapState.id + ".") || value.hasPrefix(UILibraryGlobeState.id + ".")
            || value.hasPrefix(UILibraryAgentRunState.prefix + ".")
    }
    private func commit(_ proposed: UILibraryMapRunPortsState, invalidate: Bool = true) {
        var state = proposed
        let effects = state.takeEffects()
        hooks.write(state)
        consume(effects)
        if invalidate { hooks.invalidate() }
    }
    private func consume(_ effects: [UILibraryMapRunPortsState.Effect]) {
        pendingEffects.append(contentsOf: effects)
        guard !consuming else { return }
        consuming = true
        defer { consuming = false }
        while !pendingEffects.isEmpty {
            let batch = pendingEffects
            pendingEffects.removeAll(keepingCapacity: true)
            for effect in batch {
                switch effect {
                case .map(.focus(let id)): _ = focus(id, at: hooks.clock())
                case .globe(.capturePointer(let captured)): globeCapture = captured && available
                case .globe(.focus(let id)): _ = focus(id, at: hooks.clock())
                case .run(.focus(let id)): _ = focus(id, at: hooks.clock())
                case .run(.announcement(let text)): hooks.announce(text)
                // Source/view/selection/replay events are already represented
                // by the committed helper. The root's deadline owner schedules
                // logical replay arrivals, including while unavailable.
                default: break
                }
            }
        }
    }
    /// Validates against fresh authored hits. AX-only countries/hubs are valid
    /// accessibility actions; their bounding boxes never become pointer hits.
    @discardableResult func activate(_ rawHit: HitRegion) -> Bool {
        guard available else { return false }
        var state = hooks.read()
        guard let hit = known(rawHit.value, in: state), owns(hit.value) else { return false }
        let now = hooks.clock(), handled: Bool
        if hit.value.hasPrefix(UILibraryMapState.id + ".") {
            handled = state.map.activate(hit.value, at: now)
        } else if hit.value.hasPrefix(UILibraryGlobeState.id + ".") {
            handled = state.globe.activate(hit.value, at: now)
        } else {
            handled =
                state.run.activate(hit.value, at: now)
                || hit.value == UILibraryAgentRunState.prefix + ".source."
                    + state.run.source.rawValue
                || hit.value == UILibraryAgentRunState.prefix + ".view." + state.run.mode.rawValue
        }
        guard handled else { return false }
        commit(state)
        _ = focus(hit.value, at: hooks.clock())
        return true
    }
    /// Maps a real/virtual child onto its composite's single native focus ID.
    /// The raw AX row metadata is retained by the drawing owner.
    func keyboardID(for value: String) -> String? { focusTarget(value, in: hooks.read())?.id }
    private func focusTarget(_ value: String, in state: UILibraryMapRunPortsState) -> (
        id: String, rect: OneShotUI.Rect
    )? {
        let hits = rawHits(state)
        if value == UILibraryMapState.id + ".metrics" {
            let actual = UILibraryMapState.id + ".metric." + state.map.model.metric
            return hits.first { $0.value == actual && $0.accessibilityEnabled != false }.map {
                (actual, $0.rect)
            }
        }
        if let hit = hits.first(where: { $0.value == value && $0.accessibilityEnabled != false }) {
            let id =
                value.hasPrefix(UILibraryAgentRunState.prefix + ".")
                ? hit.keyboardID ?? value : value
            return (id, hit.rect)
        }
        // A virtual child may have disappeared from the current viewport, but
        // only a real authored composite keyboard ID can receive native focus.
        if let child = hits.first(where: {
            $0.keyboardID == value && $0.accessibilityEnabled != false
        }) {
            return (value, child.rect)
        }
        return nil
    }
    @discardableResult func focus(_ value: String?, at now: Double) -> Bool {
        guard available else { return false }
        guard let value, owns(value) else {
            lastFocus = value
            var state = hooks.read()
            state.focus(nil, at: now)
            commit(state, invalidate: false)
            return false
        }
        guard let target = focusTarget(value, in: hooks.read()) else { return false }
        // A real responder transition may synchronously commit a text field.
        // Reentrant focus notifications are acknowledged without writing an old
        // helper copy. All later model mutations start from hooks.read() again.
        if focusing { return requestedFocus == target.id }
        focusing = true
        requestedFocus = target.id
        let accepted = hooks.focusedID() == target.id || hooks.focusCanvas(target.id)
        requestedFocus = nil
        focusing = false
        guard accepted else { return false }
        lastFocus = target.id
        var fresh = hooks.read()
        fresh.focus(value, at: max(now, fresh.lastTime))
        commit(fresh, invalidate: false)
        if target.rect.width > 0, target.rect.height > 0 { hooks.reveal(target.rect) }
        hooks.invalidate()
        return true
    }
    func mouseDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool {
        guard available, event.type == .leftMouseDown, viewport.contains(point.x, point.y),
            point.x.isFinite, point.y.isFinite
        else { return false }
        let now = hooks.clock()
        var state = hooks.read()
        if hit?.value == UILibraryMapState.id + ".map", let body = bodies[139],
            state.map.layout(in: body)?.map.contains(point.x, point.y) == true
        {
            state.map.pointerDown(x: point.x, y: point.y, in: body, at: now)
            let selected = state.map.model.tooltip.map {
                state.map.model.id(for: $0, id: UILibraryMapState.id)
            }
            mapPress = true
            commit(state)
            _ = focus(selected ?? UILibraryMapState.id + ".map", at: hooks.clock())
            return true
        }
        if hit?.value == UILibraryGlobeState.id + ".surface", let body = bodies[140],
            state.globe.beginDrag(x: point.x, y: point.y, in: body, at: now)
        {
            commit(state)
            return true
        }
        return false
    }
    @discardableResult func drag(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard available, [NSEvent.EventType.leftMouseDragged, .leftMouseDown].contains(event.type),
            point.x.isFinite, point.y.isFinite
        else { return false }
        if mapPress { return true }
        guard globeCapture, let body = bodies[140] else { return false }
        var state = hooks.read()
        _ = state.globe.drag(x: point.x, y: point.y, in: body, at: hooks.clock())
        commit(state)
        return true
    }
    func end(at point: CGPoint) {
        mapPress = false
        guard globeCapture else { return }
        var state = hooks.read()
        state.globe.endDrag(at: hooks.clock())
        commit(state)
    }
    func hover(_ hit: HitRegion?, at point: CGPoint?) {
        guard available else { return }
        let now = hooks.clock()
        var state = hooks.read()
        if let point, point.x.isFinite, point.y.isFinite, viewport.contains(point.x, point.y),
            hit?.value == UILibraryMapState.id + ".map", let body = bodies[139],
            state.map.layout(in: body)?.map.contains(point.x, point.y) == true
        {
            state.map.pointerMove(x: point.x, y: point.y, in: body, at: now)
        } else {
            state.map.hover(
                hit?.value.hasPrefix(UILibraryMapState.id + ".") == true ? hit?.value : nil, at: now
            )
        }
        state.globe.hover(
            hit?.value.hasPrefix(UILibraryGlobeState.id + ".") == true ? hit?.value : nil, at: now)
        _ = state.run.pointer(
            hit?.value.hasPrefix(UILibraryAgentRunState.prefix + ".") == true ? hit?.value : nil,
            at: now)
        // Pointer-following tooltips need redraws even inside one map surface.
        commit(state)
    }
    func key(_ event: NSEvent) -> Bool {
        guard available, event.type == .keyDown, let id = hooks.focusedID(), owns(id) else {
            return false
        }
        let modifiers = Self.modifiers(event)
        guard !modifiers.reservesNavigation else { return false }
        let now = hooks.clock()
        var state = hooks.read()
        let handled: Bool
        if id.hasPrefix(UILibraryMapState.id + ".") {
            guard let key = Self.mapKey(event.keyCode) else { return false }
            let actual =
                id == UILibraryMapState.id + ".metrics"
                ? UILibraryMapState.id + ".metric." + state.map.model.metric : id
            handled = state.map.key(key, from: actual, at: now, modifiers: modifiers)
        } else if id.hasPrefix(UILibraryGlobeState.id + ".") {
            guard let key = Self.globeKey(event.keyCode) else { return false }
            handled = state.globe.key(key, from: id, at: now, modifiers: modifiers)
        } else {
            guard let key = Self.runKey(event.keyCode) else { return false }
            handled = state.run.key(
                key, focused: id, at: now, alt: modifiers.contains(.option),
                control: modifiers.contains(.control), meta: modifiers.contains(.command))
        }
        if handled { commit(state) }
        return handled
    }
    /// Deltas use the helper's content-coordinate convention. Once a run panel
    /// is routed, the parent receives only its unconsumed remainder, exactly once.
    /// Map/globe vertical wheel input passes through untouched to the gallery.
    func scroll(
        _ event: NSEvent, at point: CGPoint,
        chainRemainder: (_ vertical: Double, _ horizontal: Double) -> Void
    ) -> Bool {
        guard available, event.type == .scrollWheel,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            viewport.contains(point.x, point.y), bodies[141] != nil
        else { return false }
        var state = hooks.read()
        guard state.run.panel.contains(point.x, point.y), state.run.visible else { return false }
        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
        var vertical = -Double(event.scrollingDeltaY) * factor,
            horizontal = -Double(event.scrollingDeltaX) * factor
        if event.modifierFlags.contains(.shift), horizontal == 0 {
            horizontal = vertical
            vertical = 0
        }
        guard vertical.isFinite, horizontal.isFinite else { return false }
        let result = state.run.scrollResult(
            by: vertical, horizontal: horizontal, atX: point.x, y: point.y, at: hooks.clock())
        commit(state, invalidate: result.handled)
        if result.remainderVertical != 0 || result.remainderHorizontal != 0 {
            chainRemainder(result.remainderVertical, result.remainderHorizontal)
        }
        return true
    }
    func cancel(at now: Double) {
        mapPress = false
        var state = hooks.read()
        state.globe.endDrag(at: now, cancelled: true)
        state.map.outside(at: now)
        state.map.hideTooltip(at: now)
        state.globe.outside(at: now)
        _ = state.run.pointer(nil, at: now)
        globeCapture = false
        commit(state, invalidate: false)
        // Recorded run replay is intentionally left alive for the root's
        // logical-deadline scheduler, including while this host is unavailable.
    }
    /// Keyboard-only copies. Pointer and AX must keep the original hit array.
    /// Each virtual row composite contributes one group stop rather than one Tab
    /// stop per rendered row. Source/view tabs and metrics retain selected stops.
    func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        let state = hooks.read(), base = state.navigationCandidates(hits: hits),
            prefix = UILibraryAgentRunState.prefix + ".run"
        var result: [HitRegion] = [], seen = Set<String>()
        let children = Set(
            base.compactMap { hit -> String? in
                guard hit.value.hasPrefix(prefix), let id = hit.keyboardID, id != hit.value,
                    hit.accessibilityEnabled != false, hit.accessibilityHidden != true
                else { return nil }
                return id
            })
        for hit in base {
            if hit.value.hasPrefix(prefix), let id = hit.keyboardID, id != hit.value { continue }
            if children.contains(hit.value) {
                guard seen.insert(hit.value).inserted else { continue }
                var group = hit
                group.keyboardID = hit.value
                group.accessibilityOnly = false
                group.accessibilityRole = .group
                result.append(group)
            } else {
                result.append(hit)
            }
        }
        for id in children.sorted() where !seen.contains(id) {
            guard
                var group = base.first(where: {
                    $0.keyboardID == id && $0.rect.width > 0 && $0.rect.height > 0
                        && $0.accessibilityEnabled != false && $0.accessibilityHidden != true
                })
            else { continue }
            group.value = id
            group.keyboardID = id
            group.accessibilityOnly = false
            group.accessibilityRole = .group
            result.append(group)
        }
        return result
    }
    private static func modifiers(_ event: NSEvent) -> UICompositeModifiers {
        var result: UICompositeModifiers = []
        if event.modifierFlags.contains(.command) { result.insert(.command) }
        if event.modifierFlags.contains(.control) { result.insert(.control) }
        if event.modifierFlags.contains(.option) { result.insert(.option) }
        if event.modifierFlags.contains(.shift) { result.insert(.shift) }
        return result
    }
    private static func mapKey(_ code: UInt16) -> UIWorldMap.Key? {
        switch code {
        case 123: return .left
        case 124: return .right
        case 126: return .up
        case 125: return .down
        case 115: return .home
        case 119: return .end
        case 36, 76: return .enter
        case 49: return .space
        case 53: return .escape
        default: return nil
        }
    }
    private static func globeKey(_ code: UInt16) -> UIGlobe.Key? {
        switch code {
        case 123: return .left
        case 124: return .right
        case 126: return .up
        case 125: return .down
        case 115: return .home
        case 119: return .end
        case 36, 76: return .enter
        case 49: return .space
        case 53: return .escape
        default: return nil
        }
    }
    private static func runKey(_ code: UInt16) -> UILibraryAgentRunState.Key? {
        switch code {
        case 123: return .left
        case 124: return .right
        case 126: return .up
        case 125: return .down
        case 115: return .home
        case 119: return .end
        case 116: return .pageUp
        case 121: return .pageDown
        case 36, 76: return .enter
        case 49: return .space
        case 53: return .escape
        default: return nil
        }
    }
}
