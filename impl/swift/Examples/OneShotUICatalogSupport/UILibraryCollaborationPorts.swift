import StingRender
@testable import OneShotUI

public extension UILibrary {
    static func collaborationBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: (127...130).map { index in
                let card = card(index, width: width, scroll: scroll)
                return (index, Rect(card.x + 20, card.y, max(0, card.width - 40), card.height))
            })
    }
}

/// Sample all four owners before outer row planning. Copy-on-write storage
/// keeps gallery layout closures small while preserving independent snapshots.
public struct UILibraryCollaborationPortsState: GalleryOwner {
    private final class Storage: @unchecked Sendable {
        var comments: UILibraryAnchoredCommentsState
        var presence: UILibraryLivePresenceState
        var inbox: UILibraryChatInboxState
        var notifications: UILibraryNotificationsState
        init() {
            comments = UILibraryAnchoredCommentsState()
            presence = UILibraryLivePresenceState()
            inbox = UILibraryChatInboxState()
            notifications = UILibraryNotificationsState()
        }
        init(copying other: Storage) {
            comments = other.comments
            presence = other.presence
            inbox = other.inbox
            notifications = other.notifications
        }
    }
    private var storage = Storage()
    public init() {}
    private mutating func makeUnique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }
    public var comments: UILibraryAnchoredCommentsState {
        get { storage.comments }
        _modify {
            makeUnique()
            yield &storage.comments
        }
    }
    public var presence: UILibraryLivePresenceState {
        get { storage.presence }
        _modify {
            makeUnique()
            yield &storage.presence
        }
    }
    public var inbox: UILibraryChatInboxState {
        get { storage.inbox }
        _modify {
            makeUnique()
            yield &storage.inbox
        }
    }
    public var notifications: UILibraryNotificationsState {
        get { storage.notifications }
        _modify {
            makeUnique()
            yield &storage.notifications
        }
    }
    public var heights: [Int: Double] {
        [
            127: comments.contentHeight, 128: presence.contentHeight, 129: inbox.contentHeight,
            130: notifications.contentHeight,
        ]
    }
    public var isAnimating: Bool {
        comments.isAnimating || presence.isAnimating || inbox.isAnimating
            || notifications.isAnimating
    }
    public var nextDeadline: Double? {
        [
            comments.nextDeadline, presence.nextDeadline, inbox.nextDeadline,
            notifications.nextDeadline,
        ].compactMap { $0 }.min()
    }
    /// Settle the clock-driven row exits before sampling the immutable outer
    /// height. Reuse prior actual visibility; measurement never invents it.
    public mutating func advancePresentation(at now: Double, reducedMotion: Bool = false) {
        comments.edit(at: now) { model in
            model.advance(at: now, visible: model.visible, reducedMotion: reducedMotion)
        }
    }
    public mutating func measure(_ context: GalleryMeasureContext) {
        advancePresentation(at: context.time, reducedMotion: context.reducedMotion)
        let columnWidth = context.columnWidth, fullWidth = context.fullWidth,
            viewport = context.viewport, coarse = context.coarse
        comments.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        presence.measure(width: columnWidth, viewportWidth: viewport.width, coarse: coarse)
        inbox.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        notifications.measure(width: columnWidth, viewportWidth: viewport.width, coarse: coarse)
    }
    public func draw(
        _ index: Int, in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        switch index {
        case 127:
            comments.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                into: &list)
        case 128: presence.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 129:
            let native = Set(inbox.editors.filter { nativeInputs.contains($0.id) }.map(\.editor))
            inbox.draw(nativeEditors: native, focused: focused, hovered: hovered, into: &list)
        case 130: notifications.draw(in: body, focused: focused, hovered: hovered, into: &list)
        default: break
        }
    }
    public func drawOverlays(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        inbox.drawOverlays(into: &list)
        comments.drawOverlays(viewport: viewport, focused: focused, into: &list)
        presence.drawOverlay(viewport: viewport, focused: focused, hovered: hovered, into: &list)
        notifications.drawOverlay(
            viewport: viewport, focused: focused, hovered: hovered, into: &list)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, now = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        if let body = bodies[127] {
            comments.prepare(
                in: body, viewport: viewport, at: now, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[128] {
            presence.prepare(
                in: body, viewport: viewport, at: now, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[129] {
            inbox.prepare(
                in: body, viewport: viewport, at: now, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[130] {
            notifications.prepare(
                in: body, viewport: viewport, at: now, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
    }
}
