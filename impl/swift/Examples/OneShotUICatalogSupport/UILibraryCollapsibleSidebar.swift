import StingRender
import Foundation
import OneShotUI

/// NavigationSection's Northwind fixture and exact SidebarPage placeholder grid.
/// Application pages belong to the host; the SDK supplies navigation chrome.
public struct UILibraryCollapsibleSidebarState: Sendable {
    public static let id = "nav.sidebar", cardIndex = 165, title = "Collapsible sidebar"
    public static let caption =
        "App navigation that folds to icons. Labels become tooltips when collapsed."
    public static let entries: [UICollapsibleSidebar.Entry] = [
        .item(.init("home", "Home", icon: .workspace, symbol: .home)),
        .item(.init("inbox", "Inbox", icon: .message, count: 4, symbol: .inbox)),
        .item(.init("projects", "Projects", icon: .folder)),
        .item(.init("analytics", "Analytics", icon: .chart)), .heading("Workspace"),
        .item(.init("team", "Team", icon: .person, symbol: .users)),
        .item(.init("settings", "Settings", icon: .settings)),
    ]
    public typealias Effect = UICollapsibleSidebar.Effect
    public private(set) var model = UICollapsibleSidebar(
        items: Self.entries, title: "Northwind", user: .init("Alex Lee", detail: "Pro plan"))
    public private(set) var height = 0.0, lastTime = 0.0, metricRevision = 0,
        contentBounds = Rect(0, 0, 0, 0)
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public var focusedID: String? { model.focusedID }
    private var width = -1.0, top = 0.0, captionLines: [String] = [], body = Rect(0, 0, 0, 0),
        viewport = Rect(0, 0, 0, 0), available = false, reduced = false, coarse = false,
        disposed = false
    private var headerCommands: [DrawCommand] = []
    public init() {}
    private func accepts(_ t: Double) -> Bool { !disposed && t.isFinite && t >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at time: Double = 0, coarse: Bool = false
    ) -> Double {
        guard accepts(time), width.isFinite, width >= 0, width <= 16384, viewportWidth.isFinite,
            viewportWidth >= 0
        else { return height }
        lastTime = time
        if self.width != width {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            self.width = width
            metricRevision += 1
        }
        top = 44 + Double(max(1, captionLines.count)) * 16 + 16
        height = top + 400 + 20
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.width <= 16384, body.height >= 0,
            viewport.width >= 0, viewport.height >= 0
        else { return }
        _ = measure(width: body.width, viewportWidth: viewport.width, at: time, coarse: coarse)
        self.body = body
        self.viewport = viewport
        self.available = available
        reduced = reducedMotion
        self.coarse = coarse
        contentBounds = Rect(body.x, body.y + top, body.width, 400)
        model.prepare(
            in: contentBounds, viewport: viewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse, id: Self.id)
        var list = DisplayList(width: body.width, height: height)
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init(Self.title, .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        headerCommands = list.commands
    }
    private mutating func refresh(at time: Double) {
        prepare(
            in: body, viewport: viewport, at: time, available: available, reducedMotion: reduced,
            coarse: coarse)
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        let accepted = model.activate(value, at: time)
        if accepted { refresh(at: time) }
        return accepted
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, at time: Double,
        modifiers: UICompositeModifiers = [], isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time) else { return false }
        let accepted: Bool
        if (key == "Enter" || key == " "), let focused, modifiers.isEmpty, !isEditing, !isComposing
        {
            accepted = model.activate(focused, at: time)
        } else {
            accepted = model.key(
                key, at: time, modifiers: modifiers, isEditing: isEditing, isComposing: isComposing)
        }
        if accepted { refresh(at: time) }
        return accepted
    }
    public mutating func hover(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        model.hover(id, at: time)
        lastTime = time
    }
    public mutating func hoverHit(_ id: String?, at time: Double) { hover(id, at: time) }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        model.focus(id, at: time)
        lastTime = time
    }
    public mutating func takeEffects() -> [Effect] { model.takeEffects() }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        model.unmount(at: time)
        disposed = true
        available = false
        lastTime = time
        headerCommands = []
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard !disposed, body == self.body else { return }
        list.commands.append(contentsOf: headerCommands)
        model.draw(id: Self.id, focused: focused, hovered: hovered, into: &list) { panel, list in
            guard let item = panel.item else { return }
            let
                r = Rect(
                    panel.bounds.x, panel.bounds.y + panel.offsetY, panel.bounds.width,
                    panel.bounds.height), p = panel.opacity
            UICollapsibleSidebar.drawIcon(
                item, in: Rect(r.x, r.y + 3, 16, 16), ink: .muted.opacity(p), into: &list)
            list.commands.append(
                .styledText(
                    Rect(
                        r.x + (item.icon == nil && item.symbol == nil ? 0 : 24), r.y,
                        max(0, r.width - (item.icon == nil && item.symbol == nil ? 0 : 24)), 26),
                    [.init(item.label, .text.opacity(p), style: .init(bold: true))], 16, false))
            let gap = 10.0, w = max(0, (r.width - 2 * gap) / 3)
            for index in 0..<3 {
                let box = Rect(r.x + Double(index) * (w + gap), r.y + 36, w, 70)
                list.commands.append(.rounded(box, 6, .panel.opacity(p)))
                list.commands.append(.roundedStroke(box.inset(0.5), 6, 1, .line.opacity(p)))
            }
            let lower = Rect(r.x, r.y + 118, r.width, max(80, r.height - 118))
            list.commands.append(.rounded(lower, 6, .panel.opacity(p)))
            list.commands.append(.roundedStroke(lower.inset(0.5), 6, 1, .line.opacity(p)))
        }
    }
    public func drawOverlays(into list: inout DisplayList) { model.drawOverlays(into: &list) }
}
