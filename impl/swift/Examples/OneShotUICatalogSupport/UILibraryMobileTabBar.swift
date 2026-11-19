import StingRender
import Foundation
import OneShotUI

/// Authored NavPhoneDemo composition; the reusable SDK bar has no phone sizing.
public struct UILibraryMobileTabBarState: Sendable {
    public static let id = "navigation.mobile"
    public static let caption = "Sliding indicator, centre action, badge"
    public struct Row: Sendable {
        public let title, detail: String
        public let color: Ink
    }
    public struct Page: Sendable {
        public let title: String
        public let rows: [Row]
    }
    public enum Effect: Sendable, Equatable { case toast(title: String, description: String) }
    public static let order = ["home", "search", "inbox", "profile"]
    public static let pages: [String: Page] = [
        "home": Page(
            title: "Good morning",
            rows: [
                Row(title: "Daily summary", detail: "3 new insights", color: .accent),
                Row(title: "Team standup", detail: "In 20 minutes", color: .success),
                Row(title: "Pricing v2", detail: "Review requested", color: .syntaxNumber),
                Row(title: "Weekly report", detail: "Ready to share", color: .muted),
            ]),
        "search": Page(
            title: "Search",
            rows: [
                Row(title: "Recent: pricing", detail: "12 results", color: .muted),
                Row(title: "Recent: roadmap", detail: "4 results", color: .muted),
            ]),
        "inbox": Page(
            title: "Inbox",
            rows: [
                Row(title: "Bea Kim", detail: "Can you review the deck?", color: .accent),
                Row(title: "Chris Moe", detail: "Shipped the auth fix", color: .success),
                Row(title: "Dana Ng", detail: "Lunch on Friday?", color: .warning),
            ]),
        "profile": Page(
            title: "Alex Lee",
            rows: [
                Row(title: "Settings", detail: "Account, privacy", color: .muted),
                Row(title: "Billing", detail: "Pro plan", color: .accent),
            ]),
    ]
    public private(set) var model = UIMobileTabBar(
        items: Self.items(inbox: 3), value: "home", onAction: true)
    public private(set) var selected = "home", inbox = 3, lastTime = 0.0, height = 0.0,
        contentY = 76.0, layoutRevision = 0
    public private(set) var captionLines: [String] = []
    private var width = -1.0, visible = false, reduced = false, available = false, disposed = false,
        effects: [Effect] = [], hovered: String?
    private var pageAt: Double?, direction = 1.0, pageFromX = 0.0, pageFromOpacity = 1.0,
        outgoing: [Pane] = []
    private struct Pane: Sendable {
        let value: String
        var fromX, fromOpacity, targetX: Double
        let at: Double
    }
    public init() {}
    public static func items(inbox: Int) -> [UIMobileTabBar.Item] {
        [
            .init("home", "Home", icon: .home), .init("search", "Search", icon: .system(.search)),
            .init("inbox", "Inbox", icon: .inbox, count: inbox),
            .init("profile", "Profile", icon: .system(.person)),
        ]
    }
    public var isAnimating: Bool {
        model.isAnimating || (visible && !reduced && (pageAt != nil || !outgoing.isEmpty))
    }
    public var nextDeadline: Double? { model.nextDeadline }
    public var focusOrder: [String] { model.focusOrder(id: Self.id) }
    private func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at now: Double, coarse: Bool = false
    ) -> Double {
        guard accepts(now), width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0
        else { return height }
        lastTime = now
        if self.width != width {
            self.width = width
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
            layoutRevision += 1
        }
        height = contentY + 440 + 20
        model.prepare(width: max(0, min(250, width) - 16), at: now)
        return height
    }
    public func phoneBounds(in body: Rect) -> Rect {
        let w = max(0, min(250, body.width))
        return Rect(body.x + (body.width - w) / 2, body.y + contentY, w, 440)
    }
    public func screenBounds(in body: Rect) -> Rect {
        let p = phoneBounds(in: body)
        return Rect(p.x + min(8, p.width / 2), p.y + 8, max(0, p.width - 16), 424)
    }
    public func barBounds(in body: Rect) -> Rect {
        let p = screenBounds(in: body)
        return Rect(p.x, p.y + p.height - 64, p.width, 64)
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.height >= 0, viewport.width >= 0,
            viewport.height >= 0
        else { return }
        let phone = phoneBounds(in: body), intersection = phone.clipped(to: viewport)
        self.available = available
        advance(
            at: now, visible: available && intersection.width > 0 && intersection.height > 0,
            reducedMotion: reducedMotion)
        _ = measure(width: body.width, viewportWidth: viewport.width, at: now, coarse: coarse)
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        reduced = reducedMotion
        model.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if !visible || reducedMotion {
            pageAt = nil
            outgoing = []
        } else {
            if pageAt.map({ now - $0 >= 0.35 }) == true { pageAt = nil }
            outgoing = outgoing.filter { now - $0.at < 0.35 }
        }
    }
    public var paneOffset: Double {
        pageAt.map { pageFromX * (1 - Self.spring((lastTime - $0) / 0.35)) } ?? 0
    }
    public var paneOpacity: Double {
        pageAt.map {
            min(
                1,
                max(
                    0, pageFromOpacity + (1 - pageFromOpacity) * Self.spring((lastTime - $0) / 0.35)
                ))
        } ?? 1
    }
    private mutating func pick(_ value: String, at now: Double) {
        guard Self.order.contains(value) else { return }
        if value != selected {
            direction = Double(
                (Self.order.firstIndex(of: value) ?? 0) > (Self.order.firstIndex(of: selected) ?? 0)
                    ? 1 : -1)
            if visible && !reduced {
                let priorX = paneOffset, priorOpacity = paneOpacity
                // Retarget outgoing panes from their currently sampled positions.
                outgoing = outgoing.map { pane in
                    let p = Self.spring((now - pane.at) / 0.35)
                    return Pane(
                        value: pane.value, fromX: pane.fromX + (pane.targetX - pane.fromX) * p,
                        fromOpacity: max(0, pane.fromOpacity * (1 - p)), targetX: -24 * direction,
                        at: now)
                }
                outgoing.append(
                    Pane(
                        value: selected, fromX: priorX, fromOpacity: priorOpacity,
                        targetX: -24 * direction, at: now))
                if let same = outgoing.firstIndex(where: { $0.value == value }) {
                    let pane = outgoing.remove(at: same)
                    pageFromX = pane.fromX
                    pageFromOpacity = pane.fromOpacity
                } else {
                    pageFromX = 24 * direction
                    pageFromOpacity = 0
                }
                pageAt = now
            } else {
                pageAt = nil
                outgoing = []
            }
            selected = value
            model.setValue(value, at: now)
        }
        if value == "inbox", inbox != 0 {
            inbox = 0
            model.update(items: Self.items(inbox: 0), at: now)
        }
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available else { return false }
        advance(at: now, visible: visible, reducedMotion: reduced)
        guard model.activate(value, id: Self.id, at: now) else { return false }
        drain(at: now)
        return true
    }
    @discardableResult public mutating func key(
        _ key: UIMobileTabBar.Key, target: String, at now: Double, alt: Bool = false,
        control: Bool = false, meta: Bool = false
    ) -> Bool {
        guard accepts(now), available else { return false }
        advance(at: now, visible: visible, reducedMotion: reduced)
        guard
            model.key(
                target: target, key: key, id: Self.id, at: now, alt: alt, control: control,
                meta: meta)
        else { return false }
        drain(at: now)
        return true
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, at now: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard let focused, modifiers.isEmpty, !isEditing, !isComposing else { return false }
        if key == "Enter" { return self.key(.enter, target: focused, at: now) }
        if key == " " || key == "Space" { return self.key(.space, target: focused, at: now) }
        return false
    }
    @discardableResult public mutating func focusNavigationTarget(_ value: String?, at now: Double)
        -> Bool
    {
        guard accepts(now), available || value == nil else { return false }
        let accepted = model.focusNavigationTarget(value, id: Self.id, at: now)
        if accepted { lastTime = now }
        return accepted
    }
    public mutating func focus(_ value: String?, at now: Double) {
        _ = focusNavigationTarget(value, at: now)
    }
    public mutating func hoverHit(_ value: String?, at now: Double) { _ = hover(value, at: now) }
    @discardableResult public mutating func hover(_ value: String?, at now: Double) -> Bool {
        guard accepts(now), value == nil || focusOrder.contains(value!) else { return false }
        lastTime = now
        let changed = hovered != value
        hovered = value
        return changed
    }
    private mutating func drain(at now: Double) {
        for effect in model.takeEffects() {
            switch effect {
            case .valueChanged(let value): pick(value, at: now)
            case .action:
                effects.append(.toast(title: "New post", description: "Composer would open here"))
            }
        }
    }
    public mutating func takeEffects() -> [Effect] {
        let result = effects
        effects = []
        return result
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: false, reducedMotion: reduced)
        model.unmount(at: now)
        disposed = true
        available = false
        effects = []
        hovered = nil
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard !disposed, available, body.width == width, body.width > 16, body.height > 0 else {
            return
        }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init("Mobile tab bar", .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        let phone = phoneBounds(in: body), screen = screenBounds(in: body),
            bar = barBounds(in: body),
            pane = Rect(screen.x, screen.y, screen.width, max(0, screen.height - 64))
        list.commands.append(
            .rounded(Rect(phone.x, phone.y + 6, phone.width, phone.height), 36, Ink(0, 0, 0, 0.14)))
        // The source device is a border, not a solid foreground plate behind
        // the screen. A plate leaks through translucent Glass backgrounds.
        list.commands.append(.roundedStroke(phone, 36, 8, .text))
        list.commands.append(.clipRounded(screen, 28))
        list.fill(screen, .background)
        list.commands.append(.clip(pane))
        for old in outgoing {
            let p = Self.spring((lastTime - old.at) / 0.35)
            drawPage(
                old.value, in: pane, x: old.fromX + (old.targetX - old.fromX) * p,
                opacity: max(0, old.fromOpacity * (1 - p)), into: &list)
        }
        drawPage(selected, in: pane, x: paneOffset, opacity: paneOpacity, into: &list)
        list.commands.append(.unclip)
        model.draw(
            id: Self.id, in: bar, focused: focused, hovered: hovered ?? self.hovered, into: &list)
        list.commands.append(
            .rounded(Rect(screen.x + (screen.width - 72) / 2, screen.y + 6, 72, 18), 9, .text))
        list.commands.append(.unclip)
    }
    private func drawPage(
        _ value: String, in pane: Rect, x: Double, opacity: Double, into list: inout DisplayList
    ) {
        guard let page = Self.pages[value] else { return }
        let left = pane.x + 16 + x, w = max(0, pane.width - 32)
        list.commands.append(
            .styledText(
                Rect(left, pane.y + 28, w, 29),
                [.init(page.title, .text.opacity(opacity), style: .init(bold: true))], 22, false))
        for (i, row) in page.rows.enumerated() {
            let y = pane.y + 69 + Double(i) * 55
            list.commands.append(
                .rounded(Rect(left, y + 10, 34, 34), 6, row.color.opacity(0.85 * opacity)))
            list.commands.append(
                .styledText(
                    Rect(left + 44, y + 10, max(0, w - 44), 18),
                    [.init(row.title, .text.opacity(opacity), style: .init(bold: true))], 13, false)
            )
            list.text(
                row.detail, left + 44, y + 28, max(0, w - 44), size: 11,
                ink: .muted.opacity(opacity))
            list.commands.append(.line(left, y + 54, left + w, y + 54, 1, .line.opacity(opacity)))
        }
    }
    // Pinned helpers springEasing(.2), sampled once. Motion's spring(.2,.35)
    // is represented by this finite native curve rather than an unbounded solver.
    private static let samples: [Double] = {
        let z = 0.8
        var lo = 0.5, hi = 200.0
        for _ in 0..<40 {
            let w = (lo + hi) / 2
            if exp(-z * w) / sqrt(1 - z * z) > 0.001 { lo = w } else { hi = w }
        }
        let w = hi, wd = w * sqrt(1 - z * z)
        return (0...32).map { i in
            if i == 32 { return 1 }
            let t = Double(i) / 32
            return ((1 - exp(-z * w * t) * (cos(wd * t) + z * w / wd * sin(wd * t))) * 1000)
                .rounded() / 1000
        }
    }()
    private static func spring(_ input: Double) -> Double {
        let p = min(1, max(0, input))
        if p == 1 { return 1 }
        let f = p * 32, i = Int(f)
        return samples[i] + (samples[i + 1] - samples[i]) * (f - Double(i))
    }
}
