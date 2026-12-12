import StingRender
import Foundation
@testable import OneShotUI

public extension UILibrary {
    static func mapRunPortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: (139...141).map { index in
                let frame = card(index, width: width, scroll: scroll)
                return (index, Rect(frame.x + 20, frame.y, max(0, frame.width - 40), frame.height))
            })
    }
}

/// Value-scoped geographic/agent specimens. COW protects immutable frame
/// snapshots while allowing each owner to retain its prepared drawing caches.
public struct UILibraryMapRunPortsState: GalleryOwner {
    public enum Effect: Sendable, Equatable {
        case map(UIWorldMap.Effect)
        case globe(UIGlobe.Effect)
        case run(UILibraryAgentRunState.Effect)
    }
    private final class Storage: @unchecked Sendable {
        var map: UILibraryMapState, globe: UILibraryGlobeState, run: UILibraryAgentRunState
        var lastTime = 0.0, fullWidth = 0.0, runHeight = 0.0
        var preparedBodies: [Int: Rect] = [:]
        init() {
            map = UILibraryMapState()
            globe = UILibraryGlobeState()
            run = UILibraryAgentRunState()
        }
        init(copying other: Storage) {
            map = other.map
            globe = other.globe
            run = other.run
            lastTime = other.lastTime
            fullWidth = other.fullWidth
            runHeight = other.runHeight
            preparedBodies = other.preparedBodies
        }
    }
    private var storage = Storage()
    public init() {}
    private mutating func makeUnique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }
    public var map: UILibraryMapState {
        get { storage.map }
        _modify {
            makeUnique()
            yield &storage.map
        }
    }
    public var globe: UILibraryGlobeState {
        get { storage.globe }
        _modify {
            makeUnique()
            yield &storage.globe
        }
    }
    public var run: UILibraryAgentRunState {
        get { storage.run }
        _modify {
            makeUnique()
            yield &storage.run
        }
    }
    public var lastTime: Double {
        let geo = max(map.model.lastTime, globe.model.lastTime)
        let tabs = max(run.sourceTabs.lastTime, run.viewTabs.lastTime)
        return max(storage.lastTime, max(geo, max(run.lastTime, max(run.view.lastTime, tabs))))
    }
    public var heights: [Int: Double] {
        [139: map.height, 140: globe.height, 141: storage.runHeight]
    }
    public var preparedBodies: [Int: Rect] { storage.preparedBodies }
    public var isAnimating: Bool { map.isAnimating || globe.isAnimating || run.isAnimating }
    /// Agent replay arrivals remain scheduled while all visual owners are
    /// unavailable; visibility only suspends decorative animation.
    public var nextDeadline: Double? {
        [map.nextDeadline, globe.nextDeadline, run.nextDeadline].compactMap { $0 }.min()
    }
    public var preferredFrameInterval: Double {
        let intervals: [Double?] = [
            map.isAnimating ? map.preferredFrameInterval : nil,
            globe.isAnimating ? globe.preferredFrameInterval : nil,
            run.isAnimating ? (run.coarse ? 1.0 / 30 : 1.0 / 60) : nil,
        ]
        return intervals.compactMap { $0 }.min()
            ?? min(map.preferredFrameInterval, globe.preferredFrameInterval)
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    private static func valid(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite) && rect.width >= 0
            && rect.height >= 0
    }
    /// Pure measurement does not sample a clock, advance replay or change
    /// visibility. The run helper's measured return value is retained here.
    public mutating func measure(_ context: GalleryMeasureContext) {
        let fullWidth = context.fullWidth, viewport = context.viewport, coarse = context.coarse
        guard fullWidth.isFinite, fullWidth >= 0, Self.valid(viewport) else { return }
        makeUnique()
        storage.fullWidth = fullWidth
        map.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        globe.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        storage.runHeight = run.measure(
            width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, now = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        guard accepts(now), Self.valid(viewport), bodies.values.allSatisfy(Self.valid) else {
            return
        }
        makeUnique()
        storage.lastTime = now
        // A missing body still receives a suspension tick. Retained geometry
        // avoids zero-width remeasurement, and run.prepare advances logical
        // replay arrivals even with available=false.
        let mapBody =
            bodies[139] ?? storage.preparedBodies[139] ?? Rect(0, 0, storage.fullWidth, map.height)
        let globeBody =
            bodies[140] ?? storage.preparedBodies[140]
            ?? Rect(0, 0, storage.fullWidth, globe.height)
        let runBody =
            bodies[141] ?? storage.preparedBodies[141]
            ?? Rect(0, 0, storage.fullWidth, storage.runHeight)
        map.prepare(
            in: mapBody, viewport: viewport, at: now, available: available && bodies[139] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        globe.prepare(
            in: globeBody, viewport: viewport, at: now, available: available && bodies[140] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        run.prepare(
            in: runBody, viewport: viewport, at: now, available: available && bodies[141] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        storage.runHeight = run.measure(
            width: runBody.width, viewportWidth: viewport.width, coarse: coarse)
        storage.preparedBodies.merge(bodies) { _, new in new }
    }
    @discardableResult public mutating func activate(
        _ value: String, at now: Double, touch: Bool = false
    ) -> Bool {
        guard accepts(now) else { return false }
        let handled: Bool
        if value.hasPrefix(UILibraryMapState.id + ".") {
            handled = map.activate(value, at: now, touch: touch)
        } else if value.hasPrefix(UILibraryGlobeState.id + ".") {
            handled = globe.activate(value, at: now, touch: touch)
        } else if value.hasPrefix(UILibraryAgentRunState.prefix + ".") {
            handled = run.activate(value, at: now)
        } else {
            return false
        }
        if handled {
            makeUnique()
            storage.lastTime = now
        }
        return handled
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard accepts(now), let focused, !modifiers.reservesNavigation else { return false }
        let handled: Bool
        if focused.hasPrefix(UILibraryMapState.id + "."), let translated = Self.mapKey(key) {
            handled = map.key(translated, from: focused, at: now, modifiers: modifiers)
        } else if focused.hasPrefix(UILibraryGlobeState.id + "."),
            let translated = Self.globeKey(key)
        {
            handled = globe.key(translated, from: focused, at: now, modifiers: modifiers)
        } else if focused.hasPrefix(UILibraryAgentRunState.prefix + "."),
            let translated = Self.runKey(key)
        {
            handled = run.key(translated, focused: focused, at: now)
        } else {
            return false
        }
        if handled {
            makeUnique()
            storage.lastTime = now
        }
        return handled
    }
    public mutating func hover(_ value: String?, at now: Double) {
        guard accepts(now) else { return }
        makeUnique()
        map.hover(value?.hasPrefix(UILibraryMapState.id + ".") == true ? value : nil, at: now)
        globe.hover(value?.hasPrefix(UILibraryGlobeState.id + ".") == true ? value : nil, at: now)
        _ = run.pointer(
            value?.hasPrefix(UILibraryAgentRunState.prefix + ".") == true ? value : nil, at: now)
        storage.lastTime = now
    }
    public mutating func focus(_ value: String?, at now: Double) {
        guard accepts(now) else { return }
        makeUnique()
        map.focus(value?.hasPrefix(UILibraryMapState.id + ".") == true ? value : nil, at: now)
        globe.focus(value?.hasPrefix(UILibraryGlobeState.id + ".") == true ? value : nil, at: now)
        storage.lastTime = now
    }
    public mutating func outside(at now: Double) {
        guard accepts(now) else { return }
        makeUnique()
        map.outside(at: now)
        globe.outside(at: now)
        _ = run.pointer(nil, at: now)
        storage.lastTime = now
    }
    public mutating func takeEffects() -> [Effect] {
        makeUnique()
        let mapEffects = map.takeEffects(), globeEffects = globe.takeEffects(),
            runEffects = run.takeEffects()
        return mapEffects.map(Effect.map) + globeEffects.map(Effect.globe)
            + runEffects.map(Effect.run)
    }
    /// Raw AX metadata remains intact. Only the keyboard navigation copies
    /// collapse source/view/metric groups to their currently selected member.
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        let mapPrefix = UILibraryMapState.id + ".metric."
        let candidates = hits.filter {
            $0.value != UILibraryAgentRunState.prefix + ".sources"
                && $0.value != UILibraryAgentRunState.prefix + ".views"
        }.map { hit in
            var candidate = hit
            if candidate.value.hasPrefix(mapPrefix) {
                candidate.keyboardID = UILibraryMapState.id + ".metrics"
            }
            return candidate
        }
        let stops = [
            UILibraryMapState.id + ".metrics": mapPrefix + map.model.metric,
            UILibraryAgentRunState.prefix + ".sources": UILibraryAgentRunState.prefix + ".source."
                + run.source.rawValue,
            UILibraryAgentRunState.prefix + ".views": UILibraryAgentRunState.prefix + ".view."
                + run.mode.rawValue,
        ]
        return UICompositeNavigation.collapsing(candidates, stops: stops)
    }
    public func draw(
        _ index: Int, in body: Rect, focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        switch index {
        case 139: map.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 140: globe.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 141: run.draw(in: body, focused: focused, hovered: hovered, into: &list)
        default: break
        }
    }
    /// Invoke once after specimen clips have ended.
    public func drawOverlays(viewport: Rect, into list: inout DisplayList) {
        guard map.model.visible, let body = storage.preparedBodies[139] else { return }
        map.drawOverlays(in: body, viewport: viewport, into: &list)
    }
    private static func mapKey(_ key: String) -> UIWorldMap.Key? {
        switch key {
        case "ArrowLeft", "Left": return .left
        case "ArrowRight", "Right": return .right
        case "ArrowUp", "Up": return .up
        case "ArrowDown", "Down": return .down
        case "Home": return .home
        case "End": return .end
        case "Enter": return .enter
        case " ", "Space": return .space
        case "Escape": return .escape
        default: return nil
        }
    }
    private static func globeKey(_ key: String) -> UIGlobe.Key? {
        switch key {
        case "ArrowLeft", "Left": return .left
        case "ArrowRight", "Right": return .right
        case "ArrowUp", "Up": return .up
        case "ArrowDown", "Down": return .down
        case "Home": return .home
        case "End": return .end
        case "Enter": return .enter
        case " ", "Space": return .space
        case "Escape": return .escape
        default: return nil
        }
    }
    private static func runKey(_ key: String) -> UILibraryAgentRunState.Key? {
        switch key {
        case "ArrowLeft", "Left": return .left
        case "ArrowRight", "Right": return .right
        case "ArrowUp", "Up": return .up
        case "ArrowDown", "Down": return .down
        case "Home": return .home
        case "End": return .end
        case "PageUp": return .pageUp
        case "PageDown": return .pageDown
        case "Enter": return .enter
        case " ", "Space": return .space
        case "Escape": return .escape
        default: return nil
        }
    }
}
