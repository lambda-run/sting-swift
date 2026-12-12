import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static func compositePortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: (151...153).map { index in
                let frame = card(index, width: width, scroll: scroll)
                return (index, Rect(frame.x + 20, frame.y, max(0, frame.width - 40), frame.height))
            })
    }
}

/// Pure native owners for composed form, navigation and assistant specimens.
/// Actual text responders, HTML preview, clipboard and link effects remain host-owned.
public struct UILibraryCompositePortsState: GalleryOwner {
    public enum Effect: Sendable {
        case address(UIAddressAutocomplete.Effect)
        case mega(UIMegaMenu.Effect)
        case canvas(UIAICanvas.Effect)
    }
    private final class Storage: @unchecked Sendable {
        var address: UILibraryAddressState, mega: UILibraryMegaMenuState,
            canvas: UILibraryAICanvasState
        var lastTime = 0.0, columnWidth = 0.0, fullWidth = 0.0, available = false, mounted = true
        var bodies: [Int: Rect] = [:], viewport = Rect(0, 0, 0, 0), pending: [Effect] = []
        init() {
            address = UILibraryAddressState()
            mega = UILibraryMegaMenuState()
            canvas = UILibraryAICanvasState()
        }
        init(copying source: Storage) {
            address = source.address
            mega = source.mega
            canvas = source.canvas
            lastTime = source.lastTime
            columnWidth = source.columnWidth
            fullWidth = source.fullWidth
            available = source.available
            mounted = source.mounted
            bodies = source.bodies
            viewport = source.viewport
            pending = source.pending
        }
    }
    private var storage = Storage()
    public init() {}
    private mutating func unique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }
    public var address: UILibraryAddressState {
        get { storage.address }
        _modify {
            unique()
            yield &storage.address
        }
    }
    public var mega: UILibraryMegaMenuState {
        get { storage.mega }
        _modify {
            unique()
            yield &storage.mega
        }
    }
    public var canvas: UILibraryAICanvasState {
        get { storage.canvas }
        _modify {
            unique()
            yield &storage.canvas
        }
    }
    public var lastTime: Double {
        max(storage.lastTime, max(address.lastTime, max(mega.lastTime, canvas.lastTime)))
    }
    public var heights: [Int: Double] {
        [151: address.height, 152: mega.height, 153: canvas.height]
    }
    public var preparedBodies: [Int: Rect] { storage.bodies }
    public var viewport: Rect { storage.viewport }
    public var isAnimating: Bool {
        storage.mounted && (address.isAnimating || mega.isAnimating || canvas.isAnimating)
    }
    public var nextDeadline: Double? {
        storage.mounted
            ? [address.nextDeadline, mega.nextDeadline, canvas.nextDeadline].compactMap { $0 }.min()
            : nil
    }
    public var isCapturing: Bool { false }
    public var overlayPanels: [Rect] {
        storage.available && storage.mounted ? address.overlayPanels + mega.overlayPanels : []
    }
    public static func owns(_ value: String) -> Bool {
        value.hasPrefix("forms.address.") || value.hasPrefix("navigation.mega.")
            || value.hasPrefix("ai.canvas.")
    }
    private static func valid(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height, rect.x + rect.width, rect.y + rect.height]
            .allSatisfy(\.isFinite) && rect.width >= 0 && rect.height >= 0
    }
    private func accepts(_ time: Double) -> Bool {
        storage.mounted && time.isFinite && time >= lastTime
    }
    public mutating func measure(_ context: GalleryMeasureContext) {
        let columnWidth = context.columnWidth, fullWidth = context.fullWidth,
            viewport = context.viewport, coarse = context.coarse
        guard storage.mounted, columnWidth.isFinite, columnWidth >= 0, fullWidth.isFinite,
            fullWidth >= 0, Self.valid(viewport)
        else { return }
        unique()
        storage.columnWidth = columnWidth
        storage.fullWidth = fullWidth
        _ = address.measure(width: columnWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = mega.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = canvas.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, time = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        guard accepts(time), Self.valid(viewport), bodies.values.allSatisfy(Self.valid) else {
            return
        }
        unique()
        storage.lastTime = time
        storage.available = available
        storage.viewport = viewport
        let a =
            bodies[151] ?? storage.bodies[151] ?? Rect(0, 0, storage.columnWidth, address.height)
        let b = bodies[152] ?? storage.bodies[152] ?? Rect(0, 0, storage.fullWidth, mega.height)
        let c = bodies[153] ?? storage.bodies[153] ?? Rect(0, 0, storage.fullWidth, canvas.height)
        address.prepare(
            in: a, viewport: viewport, at: time, available: available && bodies[151] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        mega.prepare(
            in: b, viewport: viewport, at: time, available: available && bodies[152] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        canvas.prepare(
            in: c, viewport: viewport, at: time, available: available && bodies[153] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        storage.bodies.merge(bodies) { _, new in new }
        collect()
    }
    private mutating func collect() {
        unique()
        guard storage.mounted else {
            storage.pending.removeAll(keepingCapacity: true)
            return
        }
        // Drain child values before mutating the parent's queue. A child _modify
        // must not clone Storage while the pending-array append owns its old value.
        let a = address.takeEffects(), m = mega.takeEffects(), c = canvas.takeEffects()
        storage.pending.append(
            contentsOf: a.map(Effect.address) + m.map(Effect.mega) + c.map(Effect.canvas))
        if !storage.available {
            storage.pending.removeAll { effect in
                switch effect {
                case .address(.focus), .address(.reveal), .mega(.focus), .mega(.reveal),
                    .canvas(.focus), .canvas(.reveal):
                    return true
                default: return false
                }
            }
        }
    }
    public mutating func takeEffects() -> [Effect] {
        collect()
        defer { storage.pending.removeAll(keepingCapacity: true) }
        return storage.pending
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), storage.available else { return false }
        let handled: Bool
        if value.hasPrefix("forms.address.") {
            handled = address.activate(value, at: time)
        } else if value.hasPrefix("navigation.mega.") {
            handled = mega.activate(value, at: time)
        } else if value.hasPrefix("ai.canvas.") {
            handled = canvas.activate(value, at: time)
        } else {
            return false
        }
        unique()
        storage.lastTime = time
        collect()
        return handled
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), storage.available else { return false }
        let handled: Bool
        if focused?.hasPrefix("forms.address.") == true {
            // Native editing modifiers retain their ordinary meaning.
            guard modifiers.intersection([.command, .control, .option]).isEmpty else {
                return false
            }
            handled = address.key(key, focused: focused, at: time, isComposing: isComposing)
        } else if focused?.hasPrefix("navigation.mega.") == true {
            handled = mega.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        } else if focused?.hasPrefix("ai.canvas.") == true {
            handled = canvas.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        } else {
            return false
        }
        // Tab can close a list while returning false for normal traversal.
        unique()
        storage.lastTime = time
        collect()
        return handled
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        address.dismissOverlays(at: time)
        mega.outside(at: time)
        canvas.cancel(at: time)
        unique()
        storage.lastTime = time
        collect()
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        address.unmount(at: time)
        mega.unmount(at: time)
        canvas.unmount(at: time)
        _ = address.takeEffects()
        _ = mega.takeEffects()
        _ = canvas.takeEffects()
        unique()
        storage.lastTime = time
        storage.available = false
        storage.mounted = false
        storage.pending.removeAll(keepingCapacity: true)
    }
    public func draw(
        _ index: Int, in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard storage.mounted else { return }
        switch index {
        case 151:
            address.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                into: &list)
        case 152: mega.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 153:
            canvas.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                into: &list)
        default: break
        }
    }
    public func drawOverlays(
        viewport: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard storage.mounted else { return }
        // Mega panels are intentionally confined to their420pt host and paint
        // there; only the address popup escapes its specimen's card clip.
        address.drawOverlays(viewport: viewport, into: &list)
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        guard storage.mounted, storage.available else {
            return hits.filter { !Self.owns($0.value) }
        }
        let addressFields = Set(address.fields.map(\.id)),
            canvasIDs = Set(
                canvas.navigationCandidates(hits: hits.filter { $0.value.hasPrefix("ai.canvas.") })
                    .map(\.value))
        let megaHits = Dictionary(
            hits.filter { $0.value.hasPrefix("navigation.mega.") }.map { ($0.value, $0) },
            uniquingKeysWith: { first, _ in first })
        let orderedMega = mega.model.tabStops.compactMap { megaHits[$0] }
        var result: [HitRegion] = [], insertedMega = false
        for hit in hits {
            if hit.value.hasPrefix("forms.address.") {
                if addressFields.contains(hit.value) { result.append(hit) }
            } else if hit.value.hasPrefix("navigation.mega.") {
                if !insertedMega {
                    result.append(contentsOf: orderedMega)
                    insertedMega = true
                }
            } else if hit.value.hasPrefix("ai.canvas.") {
                if canvasIDs.contains(hit.value) { result.append(hit) }
            } else {
                result.append(hit)
            }
        }
        return result
    }
    public mutating func scroll(
        by delta: Double, horizontal: Double = 0, x: Double, y: Double, at time: Double
    ) -> UIAICanvas.ScrollResult {
        let dy = delta.isFinite ? delta : 0, dx = horizontal.isFinite ? horizontal : 0
        guard accepts(time), storage.available, x.isFinite, y.isFinite else {
            return .init(remainderVertical: dy, remainderHorizontal: dx)
        }
        let result: UIAICanvas.ScrollResult
        if address.overlayPanels.contains(where: { $0.contains(x, y) }) {
            let r = address.scrollResult(by: dy, horizontal: dx, x: x, y: y, at: time)
            result = .init(
                consumedVertical: r.consumedVertical, remainderVertical: r.remainderVertical,
                remainderHorizontal: r.remainderHorizontal)
        } else if mega.host.contains(x, y) {
            let r = mega.scrollResult(by: dy, horizontal: dx, x: x, y: y, at: time)
            result = .init(
                consumedVertical: r.consumedVertical, consumedHorizontal: r.consumedHorizontal,
                remainderVertical: r.remainderVertical, remainderHorizontal: r.remainderHorizontal)
        } else if storage.bodies[153]?.contains(x, y) == true {
            result = canvas.scroll(by: dy, horizontal: dx, x: x, y: y, at: time)
        } else {
            return .init(remainderVertical: dy, remainderHorizontal: dx)
        }
        unique()
        storage.lastTime = time
        collect()
        return result
    }
}
