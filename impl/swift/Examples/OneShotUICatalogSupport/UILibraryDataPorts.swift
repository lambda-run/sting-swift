import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static func dataPortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: [148, 149, 150, 164].map { index in
                let frame = card(index, width: width, scroll: scroll)
                return (index, Rect(frame.x + 20, frame.y, max(0, frame.width - 40), frame.height))
            })
    }
}

/// Shared pure owner for data inspection. Native text, clipboard and save
/// operations are acknowledged by the host; CPU fixtures never use the desktop.
public struct UILibraryDataPortsState: GalleryOwner {
    public enum Effect: Sendable {
        case gridBasic(UIDataGridView.Effect)
        case grid50k(UIDataGridView.Effect)
        case gridServer(UIDataGridView.Effect)
        case binary(UIBinaryView.Effect)
    }
    private final class Storage: @unchecked Sendable {
        var gridBasic: UILibraryDataGridState, grid50k: UILibraryDataGridState,
            gridServer: UILibraryDataGridState
        var binary: UILibraryBinaryState
        var toasts: UILibraryPageToastsState
        var lastTime = 0.0, width = 0.0, available = false
        var bodies: [Int: Rect] = [:], viewport = Rect(0, 0, 0, 0), pending: [Effect] = []
        init(searchClock: (@Sendable () -> Double)?, deferLargeGrid: Bool) {
            gridBasic = UILibraryDataGridState(kind: .basic, searchClock: searchClock)
            grid50k = UILibraryDataGridState(kind: .large, searchClock: searchClock, deferLargeGrid: deferLargeGrid)
            gridServer = UILibraryDataGridState(kind: .server, searchClock: searchClock)
            binary = UILibraryBinaryState()
            toasts = UILibraryPageToastsState(idPrefix: "data.toast")
        }
        init(copying source: Storage) {
            gridBasic = source.gridBasic
            grid50k = source.grid50k
            gridServer = source.gridServer
            binary = source.binary
            toasts = source.toasts
            lastTime = source.lastTime
            width = source.width
            available = source.available
            bodies = source.bodies
            viewport = source.viewport
            pending = source.pending
        }
    }
    private var storage: Storage
    public init(searchClock: (@Sendable () -> Double)? = nil, deferLargeGrid: Bool = false) {
        storage = Storage(searchClock: searchClock, deferLargeGrid: deferLargeGrid)
    }
    private mutating func unique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }
    public var gridBasic: UILibraryDataGridState {
        get { storage.gridBasic }
        _modify {
            unique()
            yield &storage.gridBasic
        }
    }
    public var grid50k: UILibraryDataGridState {
        get { storage.grid50k }
        _modify {
            unique()
            yield &storage.grid50k
        }
    }
    public var gridServer: UILibraryDataGridState {
        get { storage.gridServer }
        _modify {
            unique()
            yield &storage.gridServer
        }
    }
    public var binary: UILibraryBinaryState {
        get { storage.binary }
        _modify {
            unique()
            yield &storage.binary
        }
    }
    public var lastTime: Double {
        max(
            storage.lastTime,
            max(
                gridBasic.lastTime,
                max(
                    grid50k.lastTime,
                    max(gridServer.lastTime, max(binary.lastTime, storage.toasts.lastTime)))))
    }
    public var heights: [Int: Double] {
        [148: grid50k.height, 149: gridServer.height, 150: binary.height, 164: gridBasic.height]
    }
    public var preparedBodies: [Int: Rect] { storage.bodies }
    public var viewport: Rect { storage.viewport }
    public var available: Bool { storage.available }
    public var isAnimating: Bool {
        gridBasic.isAnimating || grid50k.isAnimating || gridServer.isAnimating || binary.isAnimating
            || storage.toasts.isAnimating
    }
    public var nextDeadline: Double? {
        [
            gridBasic.nextDeadline, grid50k.nextDeadline, gridServer.nextDeadline,
            binary.nextDeadline, storage.toasts.nextDeadline,
        ].compactMap { $0 }.min()
    }
    public var isCapturing: Bool {
        gridBasic.isCapturing || grid50k.isCapturing || gridServer.isCapturing || binary.isCapturing
    }
    public var overlayPanels: [Rect] {
        gridBasic.overlayPanels + grid50k.overlayPanels + gridServer.overlayPanels
            + storage.toasts.bounds
    }
    public static func owns(_ value: String) -> Bool {
        value.hasPrefix("data.gridBasic.") || value.hasPrefix("data.grid50k.")
            || value.hasPrefix("data.gridServer.") || value.hasPrefix("code.binary.")
            || value.hasPrefix("data.toast.")
    }
    private static func valid(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite) && rect.width >= 0
            && rect.height >= 0
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    public mutating func measure(_ context: GalleryMeasureContext) {
        let fullWidth = context.fullWidth, viewport = context.viewport, coarse = context.coarse
        guard fullWidth.isFinite, fullWidth >= 0, Self.valid(viewport) else { return }
        unique()
        storage.width = fullWidth
        _ = gridBasic.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = grid50k.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = gridServer.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = binary.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, time = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse, feedbackPaused = context.feedbackPaused
        guard accepts(time), Self.valid(viewport), bodies.values.allSatisfy(Self.valid) else {
            return
        }
        unique()
        storage.lastTime = time
        storage.available = available
        storage.viewport = viewport
        let a = bodies[148] ?? storage.bodies[148] ?? Rect(0, 0, storage.width, grid50k.height)
        let b = bodies[149] ?? storage.bodies[149] ?? Rect(0, 0, storage.width, gridServer.height)
        let c = bodies[150] ?? storage.bodies[150] ?? Rect(0, 0, storage.width, binary.height)
        let d = bodies[164] ?? storage.bodies[164] ?? Rect(0, 0, storage.width, gridBasic.height)
        gridBasic.prepare(
            in: d, viewport: viewport, at: time, available: available && bodies[164] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        grid50k.prepare(
            in: a, viewport: viewport, at: time, available: available && bodies[148] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        gridServer.prepare(
            in: b, viewport: viewport, at: time, available: available && bodies[149] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        binary.prepare(
            in: c, viewport: viewport, at: time, available: available && bodies[150] != nil,
            reducedMotion: reducedMotion, coarse: coarse)
        storage.bodies.merge(bodies) { _, new in new }
        storage.toasts.advance(
            at: time, available: available, reducedMotion: reducedMotion, viewport: viewport,
            paused: feedbackPaused)
        collect()
    }
    private mutating func collect() {
        unique()
        // Drain before append: child _modify must not clone a retained Storage
        // while evaluating the right-hand side of its pending-array mutation.
        let a = grid50k.takeEffects(), b = gridServer.takeEffects(), c = binary.takeEffects(),
            d = gridBasic.takeEffects()
        for (name, effects) in [("basic", d), ("large", a), ("server", b)] {
            for effect in effects {
                if case .model(.toast(let toast)) = effect {
                    let action = toast.undoGeneration.map {
                        UILibraryPageToastsState.Action(name + ".undo." + String($0), label: "Undo")
                    }
                    storage.toasts.enqueue(
                        title: toast.title, description: toast.description ?? "",
                        tone: toast.warning ? .warning : .success, action: action, at: lastTime)
                }
            }
        }
        storage.pending.append(
            contentsOf: d.map(Effect.gridBasic) + a.map(Effect.grid50k) + b.map(Effect.gridServer)
                + c.map(Effect.binary))
    }
    public mutating func takeEffects() -> [Effect] {
        collect()
        defer { storage.pending.removeAll(keepingCapacity: true) }
        return storage.pending
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), storage.available else { return false }
        let handled: Bool
        if value.hasPrefix("data.gridBasic.") {
            handled = gridBasic.activate(value, at: time)
        } else if value.hasPrefix("data.grid50k.") {
            handled = grid50k.activate(value, at: time)
        } else if value.hasPrefix("data.gridServer.") {
            handled = gridServer.activate(value, at: time)
        } else if value.hasPrefix("code.binary.") {
            handled = binary.activate(value, at: time)
        } else if value.hasPrefix("data.toast.") {
            unique()
            handled = storage.toasts.activate(value, at: time)
            let actions = storage.toasts.takeActions()
            for action in actions {
                let parts = action.split(separator: ".")
                guard parts.count == 3, parts[1] == "undo", let generation = UInt64(parts[2]) else {
                    continue
                }
                if parts[0] == "basic" {
                    _ = gridBasic.undoDelete(generation: generation, at: time)
                } else if parts[0] == "large" {
                    _ = grid50k.undoDelete(generation: generation, at: time)
                } else if parts[0] == "server" {
                    _ = gridServer.undoDelete(generation: generation, at: time)
                }
            }
        } else {
            return false
        }
        if handled {
            unique()
            storage.lastTime = time
            collect()
        }
        return handled
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false, caretAtStart: Bool = true,
        caretAtEnd: Bool = true
    ) -> Bool {
        guard accepts(time), storage.available else { return false }
        let handled: Bool
        if focused?.hasPrefix("data.toast.") == true, let focused, (key == "Enter" || key == " "),
            !isEditing, !isComposing
        {
            return activate(focused, at: time)
        }
        if focused?.hasPrefix("data.gridBasic.") == true {
            handled = gridBasic.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing, caretAtStart: caretAtStart, caretAtEnd: caretAtEnd)
        } else if focused?.hasPrefix("data.grid50k.") == true {
            handled = grid50k.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing, caretAtStart: caretAtStart, caretAtEnd: caretAtEnd)
        } else if focused?.hasPrefix("data.gridServer.") == true {
            handled = gridServer.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing, caretAtStart: caretAtStart, caretAtEnd: caretAtEnd)
        } else if focused?.hasPrefix("code.binary.") == true {
            handled = binary.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing, caretAtStart: caretAtStart, caretAtEnd: caretAtEnd)
        } else {
            return false
        }
        if handled {
            unique()
            storage.lastTime = time
            collect()
        }
        return handled
    }
    public mutating func cancelPointer(at time: Double) {
        guard accepts(time) else { return }
        gridBasic.cancelPointer(at: time)
        grid50k.cancelPointer(at: time)
        gridServer.cancelPointer(at: time)
        binary.cancel(at: time)
        unique()
        storage.lastTime = time
        collect()
    }
    public func draw(
        _ index: Int, in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        switch index {
        case 164:
            gridBasic.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                into: &list)
        case 148:
            grid50k.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                into: &list)
        case 149:
            gridServer.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                into: &list)
        case 150:
            binary.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                into: &list)
        default: break
        }
    }
    public func drawOverlays(
        viewport: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        gridBasic.drawOverlays(
            viewport: viewport, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
            into: &list)
        grid50k.drawOverlays(
            viewport: viewport, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
            into: &list)
        gridServer.drawOverlays(
            viewport: viewport, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
            into: &list)
        storage.toasts.draw(focused: focused, hovered: hovered, into: &list)
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        binary.navigationCandidates(
            hits: gridServer.navigationCandidates(
                hits: grid50k.navigationCandidates(hits: gridBasic.navigationCandidates(hits: hits))
            ))
    }
}
