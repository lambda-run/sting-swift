import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static func showcasePortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: (156...158).map { index in
                let frame = card(index, width: width, scroll: scroll)
                return (index, Rect(frame.x + 20, frame.y, max(0, frame.width - 40), frame.height))
            })
    }
}

/// Native showcase ownership. Reference-sized outer values keep nested gallery
/// draw snapshots cheap; copied windows retain independent mutable state.
public struct UILibraryShowcasePortsState: GalleryOwner {
    private final class Storage: @unchecked Sendable {
        var terminal: UILibraryTerminalState, comparison: UILibraryModelComparisonState,
            audio: UILibraryCompactAudioState
        var available = false, mounted = true, lastTime = 0.0, columnWidth = 0.0, fullWidth = 0.0
        var bodies: [Int: Rect] = [:], viewport = Rect(0, 0, 0, 0)
        init() {
            terminal = UILibraryTerminalState()
            comparison = UILibraryModelComparisonState()
            audio = UILibraryCompactAudioState()
        }
        init(copying s: Storage) {
            terminal = s.terminal
            comparison = s.comparison
            audio = s.audio
            available = s.available
            mounted = s.mounted
            lastTime = s.lastTime
            columnWidth = s.columnWidth
            fullWidth = s.fullWidth
            bodies = s.bodies
            viewport = s.viewport
        }
    }
    private var storage = Storage()
    public init() {}
    private mutating func unique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }
    public var terminal: UILibraryTerminalState {
        get { storage.terminal }
        _modify {
            unique()
            yield &storage.terminal
        }
    }
    public var comparison: UILibraryModelComparisonState {
        get { storage.comparison }
        _modify {
            unique()
            yield &storage.comparison
        }
    }
    public var audio: UILibraryCompactAudioState {
        get { storage.audio }
        _modify {
            unique()
            yield &storage.audio
        }
    }
    public var heights: [Int: Double] {
        [156: terminal.height, 157: comparison.height, 158: audio.height]
    }
    public var isAnimating: Bool {
        storage.mounted && (terminal.isAnimating || comparison.isAnimating || audio.isAnimating)
    }
    public var nextDeadline: Double? {
        storage.mounted
            ? [terminal.nextDeadline, comparison.nextDeadline, audio.nextDeadline].compactMap { $0 }
                .min() : nil
    }
    public var isCapturing: Bool { storage.mounted && audio.isCapturing }
    public static func owns(_ id: String) -> Bool {
        id.hasPrefix("code.terminal.") || id.hasPrefix("ai.comparison.")
            || id.hasPrefix("media.compact.")
    }
    private static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy(\.isFinite)
            && r.width >= 0 && r.height >= 0 && r.width <= 16384 && r.height <= 65536
    }
    public mutating func measure(_ context: GalleryMeasureContext) {
        let columnWidth = context.columnWidth, fullWidth = context.fullWidth,
            viewport = context.viewport, time = context.time, coarse = context.coarse
        guard storage.mounted, time.isFinite, time >= storage.lastTime, columnWidth.isFinite,
            fullWidth.isFinite, (0...16384).contains(columnWidth), (0...16384).contains(fullWidth),
            Self.valid(viewport)
        else { return }
        unique()
        storage.columnWidth = columnWidth
        storage.fullWidth = fullWidth
        terminal.measure(
            width: columnWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = comparison.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = audio.measure(
            width: columnWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, time = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        guard storage.mounted, time.isFinite, time >= storage.lastTime, Self.valid(viewport),
            bodies.values.allSatisfy(Self.valid)
        else { return }
        unique()
        storage.lastTime = time
        storage.available = available
        storage.viewport = viewport
        storage.bodies.merge(bodies) { _, new in new }
        if let body = bodies[156] {
            terminal.prepare(
                in: body, viewport: viewport, at: time, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[157] {
            comparison.prepare(
                in: body, viewport: viewport, at: time, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[158] {
            audio.prepare(
                in: body, viewport: viewport, at: time, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
    }
    @discardableResult public mutating func activate(_ id: String, at time: Double) -> Bool {
        guard storage.mounted, storage.available, time.isFinite, time >= storage.lastTime else {
            return false
        }
        if id.hasPrefix("code.terminal.") { return terminal.activate(id, at: time) }
        if id.hasPrefix("ai.comparison.") { return comparison.activate(id, at: time) }
        if id.hasPrefix("media.compact.") { return audio.activate(id, at: time) }
        return false
    }
    /// Pointer, keyboard and accessibility edits use the same portable routing.
    @discardableResult public mutating func activate(_ hit: HitRegion, at time: Double) -> Bool {
        guard storage.mounted, storage.available, time.isFinite, time >= storage.lastTime else {
            return false
        }
        let id = hit.keyboardID ?? hit.value
        if id == UILibrary.sharedAudioPlayID { return audio.toggleShared(at: time) }
        if id == UILibrary.sharedAudioRetryID { return audio.reloadShared(at: time) }
        if id == UILibrary.sharedAudioSeekID, let value = Double(hit.value), value.isFinite {
            return audio.seekShared(
                fraction: audio.sharedSnapshot.duration > 0
                    ? value / audio.sharedSnapshot.duration : 0, at: time)
        }
        if id.hasPrefix("media.compact."), hit.slider != nil, let value = Double(hit.value),
            value.isFinite
        {
            return audio.setSliderValue(value, for: id, at: time)
        }
        return activate(id, at: time)
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard storage.mounted, storage.available, time.isFinite, time >= storage.lastTime else {
            return false
        }
        if focused?.hasPrefix("ai.comparison.") == true {
            return comparison.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if focused?.hasPrefix("media.compact.") == true {
            return audio.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        return false
    }
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] {
        guard storage.mounted, storage.available else {
            return hits.filter { !Self.owns($0.value) }
        }
        let comparisonIDs = Set(comparison.navigationCandidates(hits: hits).map(\.value))
        return hits.filter {
            !$0.value.hasPrefix("ai.comparison.") || comparisonIDs.contains($0.value)
        }
    }
    public mutating func cancel(at time: Double) { audio.cancel(at: time) }
    public mutating func unmount(at time: Double) {
        guard storage.mounted, time.isFinite, time >= storage.lastTime else { return }
        comparison.unmount(at: time)
        audio.unmount(at: time)
        terminal.model.unmount(at: time)
        unique()
        storage.mounted = false
        storage.available = false
        storage.lastTime = time
    }
    public func draw(
        _ index: Int, in body: Rect, focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        guard storage.mounted else { return }
        switch index {
        case 156: terminal.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 157: comparison.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 158: audio.draw(in: body, focused: focused, hovered: hovered, into: &list)
        default: break
        }
    }
}
