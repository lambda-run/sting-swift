import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static func mediaPortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: (145...147).map { index in
                let frame = card(index, width: width, scroll: scroll)
                return (index, Rect(frame.x + 20, frame.y, max(0, frame.width - 40), frame.height))
            })
    }
}

/// Shared pure owner for both the native gallery and offscreen fixtures. The
/// host acknowledges prepared pixels and genuine native actions separately.
public struct UILibraryMediaPortsState: GalleryOwner {
    public enum Effect: Sendable, Equatable {
        case masonry(UILibraryMasonryGalleryState.Effect)
        case cards(UILibraryMediaCardsState.Effect)
        case avatar(UIAvatarCropper.Effect)
    }
    private final class Storage: @unchecked Sendable {
        var masonry: UILibraryMasonryGalleryState, cards: UILibraryMediaCardsState,
            avatar: UILibraryAvatarUploadState
        var toasts: UILibraryPageToastsState
        var lastTime = 0.0, available = false, fullWidth = 0.0, columnWidth = 0.0
        var bodies: [Int: Rect] = [:], viewport = Rect(0, 0, 0, 0), pending: [Effect] = []
        init() {
            masonry = UILibraryMasonryGalleryState()
            cards = UILibraryMediaCardsState()
            avatar = UILibraryAvatarUploadState(imageReady: false)
            toasts = UILibraryPageToastsState(idPrefix: "media.toast")
        }
        init(copying source: Storage) {
            masonry = source.masonry
            cards = source.cards
            avatar = source.avatar
            toasts = source.toasts
            lastTime = source.lastTime
            available = source.available
            fullWidth = source.fullWidth
            columnWidth = source.columnWidth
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
    public var masonry: UILibraryMasonryGalleryState {
        get { storage.masonry }
        _modify {
            unique()
            yield &storage.masonry
        }
    }
    public var cards: UILibraryMediaCardsState {
        get { storage.cards }
        _modify {
            unique()
            yield &storage.cards
        }
    }
    public var avatar: UILibraryAvatarUploadState {
        get { storage.avatar }
        _modify {
            unique()
            yield &storage.avatar
        }
    }
    public var isModal: Bool { masonry.isModal }
    public var lastTime: Double {
        max(
            storage.lastTime,
            max(
                masonry.lastTime, max(cards.lastTime, max(avatar.lastTime, storage.toasts.lastTime))
            ))
    }
    public var heights: [Int: Double] {
        [145: masonry.height, 146: cards.height, 147: avatar.height]
    }
    public var preparedBodies: [Int: Rect] { storage.bodies }
    public var viewport: Rect { storage.viewport }
    public var isAnimating: Bool {
        masonry.isAnimating || cards.isAnimating || avatar.isAnimating || storage.toasts.isAnimating
    }
    public var nextDeadline: Double? {
        [
            masonry.nextDeadline, cards.nextDeadline, avatar.nextDeadline,
            storage.toasts.nextDeadline,
        ].compactMap { $0 }.min()
    }
    public var overlayPanels: [Rect] { masonry.overlayPanels + storage.toasts.bounds }
    public var toastCount: Int { storage.toasts.count }
    public static func owns(_ value: String) -> Bool {
        value.hasPrefix("media.masonry.") || value.hasPrefix("media.cards.")
            || value.hasPrefix("media.avatar.") || value.hasPrefix("media.toast.")
    }
    private static func valid(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite) && rect.width >= 0
            && rect.height >= 0
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }

    public mutating func measure(_ context: GalleryMeasureContext) {
        let fullWidth = context.fullWidth, columnWidth = context.columnWidth,
            viewport = context.viewport, coarse = context.coarse
        guard fullWidth.isFinite, columnWidth.isFinite, fullWidth >= 0, columnWidth >= 0,
            Self.valid(viewport)
        else { return }
        unique()
        storage.fullWidth = fullWidth
        storage.columnWidth = columnWidth
        _ = masonry.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = cards.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = avatar.measure(width: columnWidth, viewportWidth: viewport.width, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport,
            overlayViewport = context.overlayViewport, time = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse, feedbackPaused = context.feedbackPaused
        guard accepts(time), Self.valid(viewport), overlayViewport.map(Self.valid) ?? true,
            bodies.values.allSatisfy(Self.valid)
        else { return }
        unique()
        storage.lastTime = time
        storage.available = available
        storage.viewport = viewport
        let a = bodies[145] ?? storage.bodies[145] ?? Rect(0, 0, storage.fullWidth, masonry.height)
        let b = bodies[146] ?? storage.bodies[146] ?? Rect(0, 0, storage.fullWidth, cards.height)
        let c = bodies[147] ?? storage.bodies[147] ?? Rect(0, 0, storage.columnWidth, avatar.height)
        masonry.prepare(
            in: a, viewport: viewport, lightboxViewport: overlayViewport, at: time,
            available: available && bodies[145] != nil, reducedMotion: reducedMotion, coarse: coarse
        )
        cards.prepare(
            in: b, viewport: viewport, at: time,
            available: available && !isModal && bodies[146] != nil, reducedMotion: reducedMotion,
            coarse: coarse)
        avatar.prepare(
            in: c, viewport: viewport, at: time,
            available: available && !isModal && bodies[147] != nil, reducedMotion: reducedMotion,
            coarse: coarse)
        storage.bodies.merge(bodies) { _, new in new }
        storage.toasts.advance(
            at: time, available: available, reducedMotion: reducedMotion, viewport: viewport,
            paused: feedbackPaused || isModal)
        collect()
    }
    private mutating func collect() {
        unique()
        let time = lastTime
        // Drain children before retaining the pending array's storage for an
        // append. Evaluating a child _modify on that append's RHS can otherwise
        // copy Storage and publish the effects into its discarded predecessor.
        let masonryEffects = masonry.takeEffects(), cardEffects = cards.takeEffects(),
            avatarEffects = avatar.takeEffects()
        for effect in masonryEffects {
            if case .toast(let title, let description, let tone) = effect {
                storage.toasts.enqueue(
                    title: title, description: description,
                    tone: tone == .success ? .success : .danger, at: time)
            }
            storage.pending.append(.masonry(effect))
        }
        storage.pending.append(contentsOf: cardEffects.map(Effect.cards))
        storage.pending.append(contentsOf: avatarEffects.map(Effect.avatar))
    }
    public mutating func takeEffects() -> [Effect] {
        collect()
        let result = storage.pending
        storage.pending.removeAll(keepingCapacity: true)
        return result
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), storage.available else { return false }
        let handled: Bool
        if value.hasPrefix("media.masonry.") {
            handled = masonry.activate(value, at: time)
        } else if !isModal, value.hasPrefix("media.cards.") {
            handled = cards.activate(value, at: time)
        } else if !isModal, value.hasPrefix("media.avatar.") {
            handled = avatar.activate(value, at: time)
        } else if !isModal, value.hasPrefix("media.toast.") {
            unique()
            handled = storage.toasts.activate(value, at: time)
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
        shift: Bool = false, isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), storage.available else { return false }
        let handled: Bool
        if isModal || focused?.hasPrefix("media.masonry.") == true {
            handled = masonry.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        } else if !isEditing, !isComposing, focused?.hasPrefix("media.cards.") == true {
            handled = cards.key(key, focused: focused, at: time, modifiers: modifiers)
        } else if !isEditing, !isComposing, focused?.hasPrefix("media.avatar.") == true,
            let mapped = Self.avatarKey(key)
        {
            handled = avatar.key(
                mapped, focused: focused, shift: shift, modifiers: modifiers, at: time)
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
    public mutating func hover(_ value: String?, x: Double?, y: Double?, at time: Double) {
        guard accepts(time), (x == nil && y == nil) || (x?.isFinite == true && y?.isFinite == true)
        else { return }
        unique()
        masonry.hover(value, at: time)
        if let body = storage.bodies[146] {
            cards.pointerMoved(x: isModal ? nil : x, y: isModal ? nil : y, in: body, at: time)
        }
        storage.toasts.pause(value?.hasPrefix("media.toast.") == true, at: time)
        storage.lastTime = time
        collect()
    }
    public mutating func focus(_ value: String?, at time: Double) {
        guard accepts(time) else { return }
        masonry.focus(value, at: time)
        unique()
        storage.lastTime = time
        collect()
    }
    public mutating func cancelPointer(at time: Double) {
        guard accepts(time) else { return }
        masonry.cancelPointer(at: time)
        avatar.cancel(at: time)
        unique()
        storage.lastTime = time
        collect()
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        masonry.unmount(at: time)
        avatar.dispose(at: time)
        unique()
        storage.available = false
        storage.lastTime = time
        collect()
    }
    public func draw(
        _ index: Int, in body: Rect, focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        switch index {
        case 145: masonry.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 146: cards.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 147: avatar.draw(in: body, focused: focused, hovered: hovered, into: &list)
        default: break
        }
    }
    public func drawOverlays(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        storage.toasts.draw(focused: focused, hovered: hovered, into: &list)
        masonry.drawOverlays(viewport: viewport, focused: focused, hovered: hovered, into: &list)
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        masonry.navigationCandidates(hits: hits)
    }
    private static func avatarKey(_ key: String) -> UIAvatarCropper.Key? {
        switch key {
        case "ArrowLeft": .left
        case "ArrowRight": .right
        case "ArrowUp": .up
        case "ArrowDown": .down
        case "Home": .home
        case "End": .end
        case "+", "=": .zoomIn
        case "-": .zoomOut
        case "Enter": .enter
        case " ", "Space": .space
        default: nil
        }
    }
}
