import StingRender
import Foundation
@testable import OneShotUI

/// Exact local Q4-planning specimen. Scheduled demo destinations are separate
/// from real user's cursorMoved callback intents; neither performs networking.
public struct UILibraryLivePresenceState: Sendable {
    public static let id = "collab.presence", bellID = "collab.presence.notifications"
    public private(set) var model: UILivePresence, bell: UINotificationBell
    public private(set) var contentHeight = 0.0, metricRevision = 0, randomDrawCount = 0
    public var height: Double { contentHeight }
    public private(set) var descriptionLines: [String] = []
    private var width = -1.0, contentY = 0.0, seed: UInt64, deadlines: [Double?] = [nil, nil, nil],
        demoActive = false, lastTime = 0.0
    private var effects: [UINotificationBell.Effect] = []
    public init(seed: UInt64 = 0x130C011AB) {
        self.seed = seed
        model = UILivePresence(
            cursors: [
                .init(id: "Bea Kim", name: "Bea Kim", color: .syntaxString, x: 0.08, y: 0.2),
                .init(id: "Chris Moe", name: "Chris Moe", color: .syntaxNumber, x: 0.28, y: 0.35),
                .init(id: "Dana Ng", name: "Dana Ng", color: .warning, x: 0.48, y: 0.5),
            ], me: .init("Alex Lee", color: .accent), label: "Q4 planning")
        bell = UINotificationBell(items: [
            .init(
                id: "n1", title: "Bea mentioned you", body: "“@alex can you review the deck?”",
                time: "3 min ago"),
            .init(id: "n2", title: "Deploy finished", body: "production · v2.4.1", time: "1 h ago"),
            .init(id: "n3", title: "Dana joined Q4 planning", time: "Yesterday", read: true),
        ])
    }
    public var isAnimating: Bool { model.isAnimating || bell.isAnimating }
    public var preferredFrameInterval: Double { 1 / 60 }
    public var nextDeadline: Double? {
        (deadlines.compactMap { $0 } + [bell.nextDeadline].compactMap { $0 }).min()
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0 else { return contentHeight }
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                "Collaborators’ cursors with names. Move your mouse in the canvas (or tap it on a phone).",
                width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        model.prepare(width: width, actionHeight: 32)
        contentHeight = contentY + model.contentSize.height + 20
        return contentHeight
    }
    public func contentBounds(in body: Rect) -> Rect? {
        guard body.width == width else { return nil }
        return Rect(body.x, body.y + contentY, width, model.contentSize.height)
    }
    public func canvasBounds(in body: Rect) -> Rect? {
        contentBounds(in: body).map { model.canvasBounds(in: $0) }
    }
    public func triggerBounds(in body: Rect) -> Rect? {
        contentBounds(in: body).map { model.actionBounds(in: $0) }
    }
    public var popupBounds: Rect? { bell.mounted ? bell.popup : nil }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard now.isFinite, now >= lastTime, now >= model.lastTime, now >= bell.lastTime else {
            return
        }
        lastTime = now
        measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        guard let canvas = canvasBounds(in: body), let trigger = triggerBounds(in: body) else {
            return
        }
        let intersection = canvas.clipped(to: viewport),
            visible = available && intersection.width > 0 && intersection.height > 0,
            active = visible && !reducedMotion
        model.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if active {
            if !demoActive { for i in deadlines.indices { deadlines[i] = now + delay() } }
            var cursors = model.cursors, changed = false
            for i in deadlines.indices {
                if let at = deadlines[i], now >= at {
                    cursors[i].x = 0.04 + random() * 0.76
                    cursors[i].y = 0.1 + random() * 0.72
                    deadlines[i] = now + delay()
                    changed = true
                }
            }
            if changed { model.synchronize(cursors: cursors, me: model.me, at: now) }
        } else {
            deadlines = [nil, nil, nil]
        }
        demoActive = active
        let t = trigger.clipped(to: viewport),
            bellVisible = available && t.width > 0 && t.height > 0
        if !bellVisible, bell.isOpen {
            bell.setOpen(false, id: Self.bellID, at: now, restoreFocus: false)
        }
        bell.advance(at: now, visible: bellVisible, reducedMotion: reducedMotion)
        bell.preparePopup(anchor: trigger, viewport: viewport)
        drainBell(at: now)
    }
    private mutating func random() -> Double {
        seed &+= 0x9E3779B97F4A7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        randomDrawCount += 1
        return Double((z ^ (z >> 31)) >> 11) / 9007199254740992
    }
    private mutating func delay() -> Double { 1 + random() * 2.5 }
    private mutating func drainBell(at now: Double) {
        for effect in bell.takeEffects() {
            if case .itemsChanged(let items) = effect {
                bell.synchronize(items: items, at: now)
            } else {
                effects.append(effect)
            }
        }
    }
    public mutating func takeEffects() -> [UINotificationBell.Effect] {
        defer { effects = [] }
        return effects
    }
    public mutating func takeCursorEffects() -> [UILivePresence.Effect] { model.takeEffects() }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        let handled = bell.activate(value, id: Self.bellID, at: now)
        drainBell(at: now)
        return handled
    }
    @discardableResult public mutating func key(
        _ key: UINotificationBell.Key, from value: String, at now: Double
    ) -> Bool {
        let handled = bell.key(key, from: value, id: Self.bellID, at: now)
        drainBell(at: now)
        return handled
    }
    public mutating func dismiss(at now: Double, restoreFocus: Bool = true) {
        bell.setOpen(false, id: Self.bellID, at: now, restoreFocus: restoreFocus)
        drainBell(at: now)
    }
    @discardableResult public mutating func pointer(
        _ point: UILivePresence.Point, in body: Rect, down: Bool = false, at now: Double? = nil
    ) -> Bool {
        guard let canvas = canvasBounds(in: body), canvas.contains(point.x, point.y) else {
            return false
        }
        let local = UILivePresence.Point(point.x - canvas.x, point.y - canvas.y)
        return down ? model.pointerDown(local, at: now) : model.pointerMove(local, at: now)
    }
    public mutating func pointerLeave(kind: UILivePresence.PointerKind, at now: Double? = nil) {
        model.pointerLeave(kind: kind, at: now)
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard let content = contentBounds(in: body), let canvas = canvasBounds(in: body),
            let trigger = triggerBounds(in: body)
        else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Live presence", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(id: Self.id, in: content, actionWidth: 32, into: &list)
        list.commands.append(.clipRounded(canvas, 8))
        list.commands.append(
            .styledText(
                Rect(canvas.x + 16, canvas.y + 16, max(0, canvas.width - 32), 22),
                [StyledTextRun("Q4 planning", .text, style: TextStyle(bold: true))], 14, false))
        for (i, fraction) in [0.92, 0.92, 0.64, 0.92, 0.64].enumerated() {
            list.commands.append(
                .rounded(
                    Rect(
                        canvas.x + 16, canvas.y + 44 + Double(i) * 17,
                        max(0, canvas.width - 32) * fraction, 9), 3, .line))
        }
        list.commands.append(.unclip)
        model.drawCursors(in: content, into: &list)
        bell.drawTrigger(
            id: Self.bellID, in: trigger, focused: focused, hovered: hovered, into: &list)
    }
    public func drawOverlay(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        bell.drawPopup(
            id: Self.bellID, viewport: viewport, focused: focused, hovered: hovered, into: &list)
    }
}
