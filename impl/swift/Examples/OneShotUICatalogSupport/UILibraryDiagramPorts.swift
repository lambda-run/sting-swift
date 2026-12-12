import StingRender
import OneShotUI

public extension UILibrary {
    static func diagramPortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: (124...126).map { index in
                let card = card(index, width: width, scroll: scroll)
                return (index, Rect(card.x + 20, card.y, max(0, card.width - 40), card.height))
            })
    }
}

/// Authored specimens share one immutable outer layout snapshot. Their SDK
/// owners retain actual interaction and motion state; this groups gallery data.
public struct UILibraryDiagramPortsState: GalleryOwner {
    // Gallery states cross several synchronous layout scopes. Keep the three
    // large owners on the heap while retaining independent value snapshots.
    // Mutation is the only route to this private storage and always detaches.
    private final class Storage: @unchecked Sendable {
        var gantt: UILibraryGanttState
        var dataFlow: UILibraryDataFlowState
        var rows: UILibraryRowGraphsState
        init() {
            gantt = UILibraryGanttState()
            dataFlow = UILibraryDataFlowState()
            rows = UILibraryRowGraphsState()
        }
        init(copying other: Storage) {
            gantt = other.gantt
            dataFlow = other.dataFlow
            rows = other.rows
        }
    }
    private var storage = Storage()
    private mutating func makeUnique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }
    public var gantt: UILibraryGanttState {
        get { storage.gantt }
        _modify {
            makeUnique()
            yield &storage.gantt
        }
    }
    public var dataFlow: UILibraryDataFlowState {
        get { storage.dataFlow }
        _modify {
            makeUnique()
            yield &storage.dataFlow
        }
    }
    public var rows: UILibraryRowGraphsState {
        get { storage.rows }
        _modify {
            makeUnique()
            yield &storage.rows
        }
    }
    public init() {}
    public var heights: [Int: Double] {
        [124: gantt.contentHeight, 125: dataFlow.height, 126: rows.contentHeight]
    }
    public var isAnimating: Bool { gantt.isAnimating || dataFlow.isAnimating || rows.isAnimating }
    public var nextDeadline: Double? {
        [gantt.nextDeadline, dataFlow.nextDeadline, rows.nextDeadline].compactMap { $0 }.min()
    }
    public mutating func measure(_ context: GalleryMeasureContext) {
        let width = context.fullWidth, viewport = context.viewport, now = context.time,
            reducedMotion = context.reducedMotion, coarse = context.coarse
        gantt.measure(
            width: width, viewportWidth: viewport.width, at: now, reducedMotion: reducedMotion,
            coarse: coarse)
        dataFlow.measure(width: width, viewportWidth: viewport.width, coarse: coarse)
        rows.measure(width: width, viewportWidth: viewport.width, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, now = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        if let body = bodies[124] {
            gantt.prepare(
                in: body, viewport: viewport, at: now, reducedMotion: reducedMotion, coarse: coarse,
                available: available)
        }
        if let body = bodies[125] {
            dataFlow.prepare(
                in: body, viewport: viewport, at: now, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[126] {
            let overlap = body.clipped(to: viewport)
            let visible = available && overlap.width > 0 && overlap.height > 0
            rows.prepare(
                in: body, viewport: viewport, viewportWidth: viewport.width, coarse: coarse,
                at: now, visible: visible, reducedMotion: reducedMotion)
        }
    }
    public func draw(
        _ index: Int, in body: Rect, nativeSearch: Bool = false, focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        switch index {
        case 124: gantt.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 125: dataFlow.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 126:
            rows.draw(nativeSearch: nativeSearch, focused: focused, hovered: hovered, into: &list)
        default: break
        }
    }
    public func drawOverlays(viewport: Rect, focused: String? = nil, into list: inout DisplayList) {
        gantt.drawOverlay(viewport: viewport, into: &list)
        rows.drawOverlays(viewport: viewport, focused: focused, into: &list)
    }
    /// Offscreen task metadata stays discoverable to AX. A separate keyboard
    /// copy keeps those genuine source Tab stops available for reveal/focus.
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] {
        rows.navigationCandidates(
            hits: dataFlow.navigationCandidates(gantt.model.navigationCandidates(hits)))
    }
}
