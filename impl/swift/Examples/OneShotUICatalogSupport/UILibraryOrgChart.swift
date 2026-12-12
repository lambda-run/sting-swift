import StingRender
import Foundation
@testable import OneShotUI

/// Exact LAYOUT_ORG from LayoutSection.tsx at83a885a. Repeated names are
/// intentional: identity belongs to id, not a person's label or avatar hash.
public enum UILibraryOrgChartFixture {
    public static let title = "Org chart",
        caption = "Hierarchy with collapsible branches. Click a node’s count to fold its team."
    public static let root: UIOrgChart.Node = .init(
        "ceo", "Alex Lee", role: "CEO",
        children: [
            .init(
                "vpd", "Bea Kim", role: "VP Design",
                children: [
                    .init("pd", "Chris Moe", role: "Product designer"),
                    .init("bd", "Eli Park", role: "Brand designer"),
                ]),
            .init(
                "vpe", "Dana Ng", role: "VP Engineering",
                children: [
                    .init(
                        "staff", "Chris Moe", role: "Staff engineer",
                        children: [
                            .init("e1", "Eli Park", role: "Engineer"),
                            .init("e2", "Bea Kim", role: "Engineer"),
                        ]), .init("plat", "Alex Lee", role: "Platform lead"),
                ]),
            .init(
                "vps", "Eli Park", role: "VP Sales",
                children: [
                    .init("ae", "Dana Ng", role: "Account exec"),
                    .init("se", "Chris Moe", role: "Solutions eng."),
                ]),
        ])
    public static func model() -> UIOrgChart { UIOrgChart(root: root, defaultCollapsed: ["staff"]) }
}

public struct UILibraryOrgChartState: Sendable {
    public static let id = "layout.orgchart"
    public private(set) var model: UIOrgChart, height = 0.0, descriptionLines: [String] = [],
        metricRevision = 0
    private var width = -1.0, contentY = 76.0, body = Rect(0, 0, 0, 0)
    public init(model: UIOrgChart = UILibraryOrgChartFixture.model()) { self.model = model }
    public var lastTime: Double { model.lastTime }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public mutating func takeEffects() -> [UIOrgChart.Effect] { model.takeEffects() }
    /// Measures the entire card, including its own header/caption and bottom20.
    /// It never samples time, changes visibility or starts a flight.
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, width <= 1_000_000, viewportWidth.isFinite,
            viewportWidth >= 0
        else { return height }
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                UILibraryOrgChartFixture.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        model.prepare(width: width, viewportWidth: viewportWidth, coarse: coarse)
        height = contentY + model.contentSize.height + 20
        return height
    }
    /// BODY = (card.x+20,card.y,card.width-40,card.height), not content y+76.
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard now.isFinite, now >= lastTime,
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.width <= 1_000_000, body.height >= 0,
            viewport.width >= 0, viewport.height >= 0
        else { return }
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        self.body = body
        guard let g = layout(in: body) else { return }
        let shown = g.canvas.clipped(to: viewport)
        model.advance(
            at: now, visible: available && shown.width > 0 && shown.height > 0,
            reducedMotion: reducedMotion)
    }
    public func contentBounds(in body: Rect) -> Rect? {
        guard body.width == width else { return nil }
        return Rect(body.x, body.y + contentY, body.width, model.contentSize.height)
    }
    public func layout(in body: Rect) -> UIOrgChart.Layout? {
        contentBounds(in: body).flatMap { model.layout(in: $0) }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard let content = contentBounds(in: body) else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [
                    StyledTextRun(
                        UILibraryOrgChartFixture.title, .text, style: TextStyle(bold: true))
                ], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(id: Self.id, in: content, focused: focused, hovered: hovered, into: &list)
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        model.activate(value, id: Self.id, at: now)
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard now.isFinite, now >= lastTime, let focused, !modifiers.reservesNavigation else {
            return false
        }
        let translated: UIOrgChart.Key
        switch key {
        case "Enter", "Return": translated = .enter
        case " ", "Space": translated = .space
        default: return false
        }
        return model.key(translated, focused: focused, id: Self.id, at: now, modifiers: modifiers)
    }
    public mutating func focus(_ value: String?, at now: Double) {
        guard let content = contentBounds(in: body) else { return }
        model.focus(value, id: Self.id, in: content, at: now)
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        guard let content = contentBounds(in: body) else { return hits }
        return model.navigationCandidates(hits, in: content, id: Self.id)
    }
    @discardableResult public mutating func beginPan(
        x: Double, y: Double, in body: Rect, at now: Double, touch: Bool = false, button: Int = 0
    ) -> Bool {
        guard let content = contentBounds(in: body) else { return false }
        return model.beginPan(x: x, y: y, in: content, at: now, touch: touch, button: button)
    }
    @discardableResult public mutating func pan(x: Double, y: Double, at now: Double) -> Bool {
        model.pan(x: x, y: y, at: now)
    }
    public mutating func endPan(at now: Double, cancelled: Bool = false) {
        model.endPan(at: now, cancelled: cancelled)
    }
    public mutating func scrollResult(
        by delta: Double, horizontal: Double = 0, atX x: Double, y: Double, in body: Rect,
        at now: Double
    ) -> UIOrgChart.ScrollResult {
        guard now.isFinite, now >= lastTime, [delta, horizontal, x, y].allSatisfy(\.isFinite),
            let content = contentBounds(in: body), let g = model.layout(in: content),
            g.viewport.contains(x, y)
        else {
            return .init(
                remainderVertical: delta.isFinite ? delta : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        }
        return model.scrollResult(by: delta, horizontal: horizontal, in: content, at: now)
    }
}
