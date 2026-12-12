import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static func layoutPortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: (142...144).map { index in
                let frame = card(index, width: width, scroll: scroll)
                return (index, Rect(frame.x + 20, frame.y, max(0, frame.width - 40), frame.height))
            })
    }
}

/// The window and offscreen fixtures share one value owner. Models receive
/// caller time; native editors, real clock sampling and pointer delivery stay
/// at the host boundary.
public struct UILibraryLayoutPortsState: GalleryOwner {
    public enum Effect: Sendable, Equatable {
        case kanban(UIKanban.Effect)
        case scheduler(UICalendarScheduler.Effect)
        case orgchart(UIOrgChart.Effect)
    }
    private final class Storage: @unchecked Sendable {
        var kanban: UILibraryKanbanState, scheduler: UILibrarySchedulerState,
            orgchart: UILibraryOrgChartState
        var toasts = UILibraryPageToastsState(idPrefix: "layout.toast")
        var lastTime = 0.0, width = 0.0, available = false
        var bodies: [Int: Rect] = [:], viewport = Rect(0, 0, 0, 0), pending: [Effect] = []
        var placement: GalleryPlacementContext?
        init(today: UICalendarDate) {
            kanban = UILibraryKanbanState()
            scheduler = UILibrarySchedulerState(today: today)
            orgchart = UILibraryOrgChartState()
        }
        init(copying other: Storage) {
            kanban = other.kanban
            scheduler = other.scheduler
            orgchart = other.orgchart
            toasts = other.toasts
            lastTime = other.lastTime
            width = other.width
            available = other.available
            bodies = other.bodies
            viewport = other.viewport
            pending = other.pending
        }
    }
    private var storage: Storage
    public init(today: UICalendarDate = UILibrarySchedulerFixture.today) {
        storage = Storage(today: today)
    }
    private mutating func prepareForMutation() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
        storage.placement = nil
    }
    public var kanban: UILibraryKanbanState {
        get { storage.kanban }
        _modify {
            prepareForMutation()
            yield &storage.kanban
        }
    }
    public var scheduler: UILibrarySchedulerState {
        get { storage.scheduler }
        _modify {
            prepareForMutation()
            yield &storage.scheduler
        }
    }
    public var orgchart: UILibraryOrgChartState {
        get { storage.orgchart }
        _modify {
            prepareForMutation()
            yield &storage.orgchart
        }
    }
    public var heights: [Int: Double] {
        [142: kanban.height, 143: scheduler.height, 144: orgchart.height]
    }
    public var lastTime: Double {
        max(
            storage.lastTime,
            max(
                kanban.lastTime,
                max(scheduler.lastTime, max(orgchart.lastTime, storage.toasts.lastTime))))
    }
    public var preparedBodies: [Int: Rect] { storage.bodies }
    public var viewport: Rect { storage.viewport }
    package func isPrepared(for context: GalleryPlacementContext) -> Bool {
        storage.placement == context
    }
    public var isAnimating: Bool {
        kanban.isAnimating || scheduler.isAnimating || orgchart.isAnimating
            || storage.toasts.isAnimating
    }
    public var nextDeadline: Double? {
        [
            kanban.nextDeadline, scheduler.nextDeadline, orgchart.nextDeadline,
            storage.toasts.nextDeadline,
        ].compactMap { $0 }.min()
    }
    public var overlayPanels: [Rect] { storage.toasts.bounds }
    public var toastCount: Int { storage.toasts.count }
    public static func owns(_ value: String) -> Bool {
        value.hasPrefix("layout.kanban.") || value.hasPrefix("layout.scheduler.")
            || value.hasPrefix("layout.orgchart.") || value.hasPrefix("layout.toast.")
    }
    private static func valid(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite) && rect.width >= 0
            && rect.height >= 0
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public mutating func measure(_ context: GalleryMeasureContext) {
        let fullWidth = context.fullWidth, viewport = context.viewport, coarse = context.coarse
        guard fullWidth.isFinite, fullWidth >= 0, Self.valid(viewport) else { return }
        prepareForMutation()
        storage.width = fullWidth
        _ = kanban.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = scheduler.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = orgchart.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, now = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse, feedbackPaused = context.feedbackPaused
        guard accepts(now), Self.valid(viewport), bodies.values.allSatisfy(Self.valid) else {
            return
        }
        prepareForMutation()
        storage.lastTime = now
        storage.viewport = viewport
        storage.available = available
        let a = bodies[142] ?? storage.bodies[142] ?? Rect(0, 0, storage.width, kanban.height)
        let b = bodies[143] ?? storage.bodies[143] ?? Rect(0, 0, storage.width, scheduler.height)
        let c = bodies[144] ?? storage.bodies[144] ?? Rect(0, 0, storage.width, orgchart.height)
        kanban.prepare(
            in: a, viewport: viewport, at: now, available: available && bodies[142] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        scheduler.prepare(
            in: b, viewport: viewport, at: now, available: available && bodies[143] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        orgchart.prepare(
            in: c, viewport: viewport, at: now, available: available && bodies[144] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        storage.bodies.merge(bodies) { _, new in new }
        storage.toasts.advance(
            at: now, available: available, reducedMotion: reducedMotion, viewport: viewport,
            paused: feedbackPaused)
        collect()
        storage.placement = context
    }
    private mutating func collect() {
        prepareForMutation()
        let time = lastTime
        let a = kanban.takeEffects(), b = scheduler.takeEffects(), c = orgchart.takeEffects()
        for effect in a {
            if case .toast(let toast) = effect {
                let tone: UIControls.Tone
                switch toast.tone {
                case .neutral: tone = .neutral
                case .accent: tone = .information
                case .ok: tone = .success
                case .warn: tone = .warning
                case .bad, .danger: tone = .danger
                }
                storage.toasts.enqueue(
                    title: toast.title, description: toast.description, tone: tone, at: time)
            }
        }
        for effect in b {
            if case .toast(let title, let description) = effect {
                storage.toasts.enqueue(title: title, description: description, at: time)
            }
        }
        storage.pending.append(
            contentsOf: a.map(Effect.kanban) + b.map(Effect.scheduler) + c.map(Effect.orgchart))
    }
    public mutating func takeEffects() -> [Effect] {
        collect()
        defer { storage.pending.removeAll(keepingCapacity: true) }
        return storage.pending
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), storage.available else { return false }
        let handled: Bool
        if value.hasPrefix("layout.kanban.") {
            handled = kanban.activate(value, at: now)
        } else if value.hasPrefix("layout.scheduler.") {
            handled = scheduler.activate(value, at: now)
        } else if value.hasPrefix("layout.orgchart.") {
            handled = orgchart.activate(value, at: now)
        } else if value.hasPrefix("layout.toast.") {
            prepareForMutation()
            handled = storage.toasts.activate(value, at: now)
        } else {
            return false
        }
        if handled {
            prepareForMutation()
            storage.lastTime = now
            collect()
        }
        return handled
    }
    @discardableResult public mutating func key(
        _ value: String, focused: String?, at now: Double, modifiers: UICompositeModifiers = [],
        shift: Bool = false, isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), storage.available, let focused else { return false }
        let handled: Bool
        if focused.hasPrefix("layout.kanban."), let key = Self.kanbanKey(value) {
            handled = kanban.key(
                key, focused: focused, at: now, alt: modifiers.contains(.option), shift: shift,
                control: modifiers.contains(.control), meta: modifiers.contains(.command),
                isEditing: isEditing, isComposing: isComposing)
        } else if focused.hasPrefix("layout.scheduler."), let key = Self.schedulerKey(value) {
            handled = scheduler.key(
                key, from: focused, shift: shift, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing, at: now)
        } else if focused.hasPrefix("layout.orgchart."), !isEditing, !isComposing {
            handled = orgchart.key(value, focused: focused, at: now, modifiers: modifiers)
        } else {
            return false
        }
        if handled {
            prepareForMutation()
            storage.lastTime = now
            collect()
        }
        return handled
    }
    public mutating func focus(_ value: String?, at now: Double) {
        guard accepts(now), storage.available else { return }
        prepareForMutation()
        kanban.focus(value?.hasPrefix("layout.kanban.") == true ? value : nil, at: now)
        orgchart.focus(value?.hasPrefix("layout.orgchart.") == true ? value : nil, at: now)
        storage.lastTime = now
        collect()
    }
    public mutating func hover(_ value: String?, at now: Double) {
        guard accepts(now) else { return }
        prepareForMutation()
        kanban.hover(value?.hasPrefix("layout.kanban.") == true ? value : nil, at: now)
        storage.toasts.pause(value?.hasPrefix("layout.toast.") == true, at: now)
        storage.lastTime = now
        collect()
    }
    public mutating func cancelPointer(at now: Double) {
        guard accepts(now) else { return }
        prepareForMutation()
        kanban.cancel(at: now)
        scheduler.cancelPointer(at: now)
        orgchart.endPan(at: now, cancelled: true)
        storage.lastTime = now
        collect()
    }
    public func draw(
        _ index: Int, in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        switch index {
        case 142:
            kanban.draw(
                in: body, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
                into: &list)
        case 143:
            scheduler.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                into: &list)
        case 144: orgchart.draw(in: body, focused: focused, hovered: hovered, into: &list)
        default: break
        }
    }
    public func drawOverlays(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        kanban.drawOverlays(viewport: viewport, into: &list)
        scheduler.drawOverlays(viewport: viewport, into: &list)
        storage.toasts.draw(focused: focused, hovered: hovered, into: &list)
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        orgchart.navigationCandidates(hits: scheduler.navigationCandidates(hits: hits))
    }
    private static func kanbanKey(_ key: String) -> UIKanban.Key? {
        switch key {
        case "ArrowLeft", "Left": return .left
        case "ArrowRight", "Right": return .right
        case "ArrowUp", "Up": return .up
        case "ArrowDown", "Down": return .down
        case "Enter", "Return": return .enter
        case " ", "Space": return .space
        case "Escape": return .escape
        default: return nil
        }
    }
    private static func schedulerKey(_ key: String) -> UICalendarScheduler.Key? {
        switch key {
        case "ArrowLeft", "Left": return .left
        case "ArrowRight", "Right": return .right
        case "ArrowUp", "Up": return .up
        case "ArrowDown", "Down": return .down
        case "Home": return .home
        case "End": return .end
        case "Enter", "Return": return .enter
        case " ", "Space": return .space
        case "Escape": return .escape
        default: return nil
        }
    }
}
