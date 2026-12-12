import StingRender
import Foundation
@testable import OneShotUI

/// Source OverlaysSection notification-centre fixture, sharing the same public
/// controlled bell as the presence action. Simulated additions require a user action.
public struct UILibraryNotificationsState: Sendable {
    public static let id = "overlays.notifications"
    public private(set) var bell: UINotificationBell
    public private(set) var contentHeight = 0.0, metricRevision = 0, descriptionLines: [String] = []
    public var height: Double { contentHeight }
    private var width = -1.0, contentY = 0.0, seed: UInt64, sequence = 3
    private var available = false
    private var effects: [UINotificationBell.Effect] = []
    public init(seed: UInt64 = 0x130BE11) {
        self.seed = seed
        bell = UINotificationBell(items: [
            Self.note("n1", "Bea Kim", "commented on", "Homepage hero", "2m ago"),
            Self.note("n2", "Chris Moe", "assigned you", "Pricing page", "1h ago"),
            Self.note("n3", "Dana Ng", "shared", "Q4 research", "3h ago"),
        ])
    }
    private static func note(
        _ id: String, _ who: String, _ what: String, _ object: String, _ time: String
    ) -> UINotificationBell.Item {
        .init(
            id: id,
            title: [
                StyledTextRun(who, .text, style: TextStyle(bold: true)),
                StyledTextRun(" " + what + " ", .text),
                StyledTextRun(object, .text, style: TextStyle(bold: true)),
            ], time: time)
    }
    public var isAnimating: Bool { bell.isAnimating }
    public var preferredFrameInterval: Double { 1 / 60 }
    public var nextDeadline: Double? { bell.nextDeadline }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0 else { return contentHeight }
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                "Unread count, mark all read. The bell shakes when something new arrives.",
                width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        contentHeight = contentY + 32 + 12 + 28 + 20
        return contentHeight
    }
    public func triggerBounds(in body: Rect) -> Rect? {
        guard body.width == width else { return nil }
        return Rect(body.x, body.y + contentY, 32, 32)
    }
    public func simulateBounds(in body: Rect) -> Rect? {
        guard body.width == width else { return nil }
        return Rect(body.x, body.y + contentY + 44, min(114, body.width), 28)
    }
    public var popupBounds: Rect? { bell.mounted ? bell.popup : nil }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard now.isFinite, now >= bell.lastTime else { return }
        let ownerClip = body.clipped(to: viewport)
        self.available = available && ownerClip.width > 0 && ownerClip.height > 0
        measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        guard let trigger = triggerBounds(in: body) else { return }
        let clip = trigger.clipped(to: viewport),
            visible = available && clip.width > 0 && clip.height > 0
        if !visible, bell.isOpen { bell.setOpen(false, id: Self.id, at: now, restoreFocus: false) }
        bell.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        bell.preparePopup(anchor: trigger, viewport: viewport)
        drain(at: now)
    }
    private mutating func drain(at now: Double) {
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
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        if value == Self.id + ".simulate", available, now.isFinite, now >= bell.lastTime {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let
                pool = [
                    ("Eli Park", "mentioned you in", "Launch plan"),
                    ("Alex Lee", "approved", "Brand refresh"),
                    ("Bea Kim", "replied to", "Copy review"),
                ], pick = pool[Int((seed >> 32) % 3)]
            sequence += 1
            bell.synchronize(
                items: Array(
                    ([Self.note("n\(sequence)", pick.0, pick.1, pick.2, "now")] + bell.items)
                        .prefix(5)), at: now)
            return true
        }
        let handled = bell.activate(value, id: Self.id, at: now)
        drain(at: now)
        return handled
    }
    @discardableResult public mutating func key(
        _ key: UINotificationBell.Key, from value: String, at now: Double
    ) -> Bool {
        if value == Self.id + ".simulate", key == .enter || key == .space {
            return activate(value, at: now)
        }
        let handled = bell.key(key, from: value, id: Self.id, at: now)
        drain(at: now)
        return handled
    }
    public mutating func dismiss(at now: Double, restoreFocus: Bool = true) {
        bell.setOpen(false, id: Self.id, at: now, restoreFocus: restoreFocus)
        drain(at: now)
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard let trigger = triggerBounds(in: body), let simulate = simulateBounds(in: body) else {
            return
        }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Notification centre", .text, style: TextStyle(bold: true))], 14,
                false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        bell.drawTrigger(id: Self.id, in: trigger, focused: focused, hovered: hovered, into: &list)
        let value = Self.id + ".simulate",
            state: UIControls.State =
                focused == value ? .focused : (hovered == value ? .hovered : .normal)
        UIControls.button(
            "Simulate new", in: simulate, state: state, action: .choose, value: value, into: &list)
    }
    public func drawOverlay(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        bell.drawPopup(
            id: Self.id, viewport: viewport, focused: focused, hovered: hovered, into: &list)
    }
}
