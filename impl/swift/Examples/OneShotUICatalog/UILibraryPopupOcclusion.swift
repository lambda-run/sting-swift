import StingAppKit
import AppKit
import QuartzCore
import OneShotUI

/// The canvas draws floating panels below AppKit subviews. Temporarily cut the
/// covered area out of those subviews, leaving their editors and focus intact.
/// This helper neither creates a window nor changes text/responder/AX focus.
@MainActor final class UILibraryPopupOcclusion {
    private weak var canvas: SurfaceCanvas?
    private let shield: UILibraryPopupShield
    private var masks: [ObjectIdentifier: Mask] = [:]

    @MainActor private final class Mask {
        weak var view: NSView?
        weak var layer: CALayer?
        let shape = CAShapeLayer()
        let wantedLayer: Bool
        var previous: CALayer?
        var bounds: CGRect?, holes: [CGRect] = [], scale: CGFloat = 0
        init(view: NSView, layer: CALayer, wantedLayer: Bool) {
            self.view = view
            self.layer = layer
            self.wantedLayer = wantedLayer
            previous = layer.mask
            shape.fillRule = .evenOdd
            shape.fillColor = CGColor(gray: 1, alpha: 1)
            shape.strokeColor = nil
            shape.lineWidth = 0
        }
        func restore() {
            guard let view, let layer, view.layer === layer, layer.mask === shape else { return }
            layer.mask = previous
            if !wantedLayer { view.wantsLayer = false }
        }
    }

    init(in canvas: SurfaceCanvas) {
        self.canvas = canvas
        shield = UILibraryPopupShield(canvas: canvas)
    }

    /// `panels` are canvas coordinates. `above` are actual native views which
    /// remain usable over ordinary panels (search field/owning async editor).
    /// Higher `blockingPanels` cover even those exemptions without resigning
    /// editors or changing their text, selection, undo, or marked composition.
    func update(panels: [OneShotUI.Rect], above: [NSView], blockingPanels: [OneShotUI.Rect] = []) {
        guard let canvas else {
            remove()
            return
        }
        func clipped(_ panels: [OneShotUI.Rect]) -> [CGRect] {
            Self.union(
                panels.compactMap { rect in
                    guard [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite),
                        rect.width > 0, rect.height > 0
                    else { return nil }
                    let clipped = CGRect(
                        x: rect.x, y: rect.y, width: rect.width, height: rect.height
                    ).intersection(canvas.bounds)
                    return clipped.isNull || clipped.isEmpty ? nil : clipped
                })
        }
        let rectangles = clipped(panels), blocking = clipped(blockingPanels)
        let allRectangles = Self.union(rectangles + blocking)
        guard !allRectangles.isEmpty else {
            remove()
            return
        }
        let exempt = above.filter {
            $0 !== canvas && $0 !== shield && $0.isDescendant(of: canvas)
                && !$0.isHiddenOrHasHiddenAncestor
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var retained = Set<ObjectIdentifier>()
        for view in canvas.subviews where view !== shield && !view.isHidden {
            let visible = view.convert(view.bounds, to: canvas).intersection(canvas.bounds)
            guard !visible.isNull, !visible.isEmpty else { continue }
            var holes =
                exempt.contains(where: { $0 === view })
                ? []
                : rectangles.compactMap { panel -> CGRect? in
                    let r = panel.intersection(visible)
                    return r.isNull || r.isEmpty ? nil : r
                }
            // An exempt descendant of a native container must survive its
            // ancestor mask. Unrelated views beneath it still get masked.
            for child in exempt where child.isDescendant(of: view) {
                let opening = child.convert(child.visibleRect, to: canvas)
                holes = holes.flatMap { Self.subtract(opening, from: $0) }
            }
            // Higher overlays cover both exempt views and exempt descendants.
            // Union after ordinary exemptions so overlapping even-odd holes do
            // not paint their shared intersection back into the native view.
            holes = Self.union(
                holes
                    + blocking.compactMap { panel -> CGRect? in
                        let r = panel.intersection(visible)
                        return r.isNull || r.isEmpty ? nil : r
                    })
            guard !holes.isEmpty else { continue }
            let id = ObjectIdentifier(view), old = masks[id]
            if let old, view.layer !== old.layer {
                old.restore()
                masks[id] = nil
            }
            let record: Mask
            if let existing = masks[id], view.layer === existing.layer {
                record = existing
            } else {
                let wantedLayer = view.wantsLayer
                if !wantedLayer { view.wantsLayer = true }
                guard let layer = view.layer else {
                    if !wantedLayer { view.wantsLayer = false }
                    continue
                }
                record = Mask(view: view, layer: layer, wantedLayer: wantedLayer)
                masks[id] = record
            }
            guard let layer = record.layer else { continue }
            retained.insert(id)
            // NSView's conversion handles flipped bounds and the backing
            // layer's own coordinate system; do not manually invert y.
            let cutouts = Self.union(
                holes.map {
                    view.convertToLayer(view.convert($0, from: canvas)).intersection(layer.bounds)
                }.filter { !$0.isNull && !$0.isEmpty })
            let bounds = layer.bounds, scale = layer.contentsScale
            if record.bounds != bounds || record.holes != cutouts || record.scale != scale {
                record.bounds = bounds
                record.holes = cutouts
                record.scale = scale
                let path = CGMutablePath()
                path.addRect(bounds)
                for rect in cutouts { path.addRect(rect) }
                record.shape.bounds = bounds
                record.shape.position = CGPoint(x: bounds.midX, y: bounds.midY)
                record.shape.contentsScale = scale
                record.shape.path = path
            }
            if layer.mask !== record.shape {
                // Core Animation explicitly does not support masks on masks.
                // Save a prior mask rather than nesting it; restore it exactly
                // when the popup is gone or the native view becomes exempt.
                record.previous = layer.mask
                layer.mask = record.shape
            }
        }
        for id in Array(masks.keys) where !retained.contains(id) {
            masks[id]?.restore()
            masks[id] = nil
        }
        shield.update(panels: allRectangles, above: exempt, blockingPanels: blocking)
        if shield.frame != canvas.bounds { shield.frame = canvas.bounds }
        if shield.superview !== canvas || canvas.subviews.last !== shield {
            canvas.addSubview(shield, positioned: .above, relativeTo: nil)
        }
    }

    func remove() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for record in masks.values { record.restore() }
        masks.removeAll()
        CATransaction.commit()
        shield.update(panels: [], above: [])
        shield.removeFromSuperview()
    }

    /// Produce disjoint rectangles: overlapping even-odd holes would otherwise
    /// incorrectly paint their intersection back into the native view.
    private static func union(_ rectangles: [CGRect]) -> [CGRect] {
        guard !rectangles.isEmpty else { return [] }
        let edges = Array(Set(rectangles.flatMap { [$0.minX, $0.maxX] })).sorted()
        var result: [CGRect] = []
        for pair in zip(edges, edges.dropFirst()) where pair.1 > pair.0 {
            var ranges: [(CGFloat, CGFloat)] = []
            for rect in rectangles where rect.minX < pair.1 && rect.maxX > pair.0 {
                ranges.append((rect.minY, rect.maxY))
            }
            ranges.sort { left, right in left.0 == right.0 ? left.1 < right.1 : left.0 < right.0 }
            var intervals: [(CGFloat, CGFloat)] = []
            for range in ranges {
                if let last = intervals.last, range.0 <= last.1 {
                    intervals[intervals.count - 1] = (last.0, max(last.1, range.1))
                } else {
                    intervals.append(range)
                }
            }
            for interval in intervals where interval.1 > interval.0 {
                if let index = result.lastIndex(where: {
                    $0.maxX == pair.0 && $0.minY == interval.0 && $0.maxY == interval.1
                }) {
                    result[index].size.width = pair.1 - result[index].minX
                } else {
                    result.append(
                        CGRect(
                            x: pair.0, y: interval.0, width: pair.1 - pair.0,
                            height: interval.1 - interval.0))
                }
            }
        }
        return result
    }
    private static func subtract(_ opening: CGRect, from rect: CGRect) -> [CGRect] {
        let overlap = rect.intersection(opening)
        guard !overlap.isNull, !overlap.isEmpty else { return [rect] }
        return [
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: overlap.minY - rect.minY),
            CGRect(
                x: rect.minX, y: overlap.maxY, width: rect.width, height: rect.maxY - overlap.maxY),
            CGRect(
                x: rect.minX, y: overlap.minY, width: overlap.minX - rect.minX,
                height: overlap.height),
            CGRect(
                x: overlap.maxX, y: overlap.minY, width: rect.maxX - overlap.maxX,
                height: overlap.height),
        ].filter { !$0.isEmpty }
    }
}

/// AppKit masks do not affect hit-testing. A transparent sibling therefore
/// sends covered native-editor events to the canvas's existing popup routing.
@MainActor private final class UILibraryPopupShield: NSView {
    @MainActor private final class WeakView {
        weak var view: NSView?
        init(_ view: NSView) { self.view = view }
    }
    private weak var canvas: SurfaceCanvas?
    private var panels: [CGRect] = [], blockingPanels: [CGRect] = [], above: [WeakView] = []
    init(canvas: SurfaceCanvas) {
        self.canvas = canvas
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        canvas?.acceptsFirstMouse(for: event) ?? false
    }
    func update(panels: [CGRect], above views: [NSView], blockingPanels: [CGRect] = []) {
        if self.panels != panels { self.panels = panels }
        if self.blockingPanels != blockingPanels { self.blockingPanels = blockingPanels }
        if above.count != views.count || !zip(above, views).allSatisfy({ $0.0.view === $0.1 }) {
            above = views.map(WeakView.init)
        }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let canvas, superview === canvas else { return nil }
        let local = convert(point, from: canvas), host = canvas.convert(local, from: self)
        guard bounds.contains(local), panels.contains(where: { $0.contains(host) }) else {
            return nil
        }
        if blockingPanels.contains(where: { $0.contains(host) }) { return self }
        for reference in above.reversed() {
            guard let view = reference.view, !view.isHiddenOrHasHiddenAncestor,
                let parent = view.superview
            else { continue }
            let inView = view.convert(host, from: canvas)
            if view.visibleRect.contains(inView) {
                // Returning the actual exempt target also prevents a later
                // masked sibling's unchanged hit-test from stealing the event.
                return view.hitTest(parent.convert(host, from: canvas)) ?? view
            }
        }
        return self
    }
    override func mouseDown(with event: NSEvent) { canvas?.mouseDown(with: event) }
    override func mouseUp(with event: NSEvent) { canvas?.mouseUp(with: event) }
    override func mouseDragged(with event: NSEvent) { canvas?.mouseDragged(with: event) }
    override func mouseMoved(with event: NSEvent) { canvas?.mouseMoved(with: event) }
    override func mouseEntered(with event: NSEvent) { canvas?.mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        guard let canvas else { return }
        if canvas.bounds.contains(canvas.convert(event.locationInWindow, from: nil)) {
            canvas.mouseMoved(with: event)
        } else {
            canvas.mouseExited(with: event)
        }
    }
    override func rightMouseDown(with event: NSEvent) { canvas?.rightMouseDown(with: event) }
    override func rightMouseUp(with event: NSEvent) { canvas?.rightMouseUp(with: event) }
    override func rightMouseDragged(with event: NSEvent) { canvas?.rightMouseDragged(with: event) }
    override func otherMouseDown(with event: NSEvent) { canvas?.otherMouseDown(with: event) }
    override func otherMouseUp(with event: NSEvent) { canvas?.otherMouseUp(with: event) }
    override func otherMouseDragged(with event: NSEvent) { canvas?.otherMouseDragged(with: event) }
    override func scrollWheel(with event: NSEvent) { canvas?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) { canvas?.magnify(with: event) }
    override func rotate(with event: NSEvent) { canvas?.rotate(with: event) }
    override func swipe(with event: NSEvent) { canvas?.swipe(with: event) }
    override func pressureChange(with event: NSEvent) { canvas?.pressureChange(with: event) }
}
