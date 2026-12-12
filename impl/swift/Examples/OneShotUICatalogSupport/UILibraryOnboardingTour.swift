import StingRender
import Foundation
import CoreText
import OneShotUI

/// Exact OverlaysSection OvTourDemo fixture, contained in the card's specimen
/// region. The reusable tour has no document-global overlay or modal lifecycle.
public struct UILibraryOnboardingTourState: Sendable {
    public static let id = "overlays.tour"
    public static let summary =
        "Spotlight steps through the UI, with a tooltip anchored to each target"
    public private(set) var model = UIOnboardingTour(steps: [
        .init(
            target: "title", title: "Your projects",
            body: "Everything you’re working on lives here."),
        .init(
            target: "new", title: "Create in one click", body: "Start a new project from any page."),
        .init(
            target: "search", title: "Find anything",
            body: "Search across projects, files and people."),
    ])
    public private(set) var contentHeight = 0.0, metricRevision = 0, lastTime = 0.0,
        descriptionLines: [String] = []
    public var height: Double { contentHeight }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    private var width = -1.0, contentY = 0.0, available = false, coarse = false
    private var effects: [UIOnboardingTour.Effect] = []
    public init() {}
    private static func textWidth(_ text: String, size: Double, bold: Bool = false) -> Double {
        let line = CTLineCreateWithAttributedString(
            TextTypography.attributed(
                [StyledTextRun(text, .text, style: TextStyle(bold: bold))], size: size))
        return ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
    private static let titleWidth = textWidth("Projects", size: 14, bold: true) + 8,
        newWidth = textWidth("New project", size: 12) + 26,
        startWidth = textWidth("Start tour", size: 12) + 26
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite else { return contentHeight }
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                Self.summary, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        self.coarse = coarse
        contentHeight = contentY + (coarse ? 269 : 265) + 20
        model.measure(width: width, coarse: coarse)
        return contentHeight
    }
    public struct Fixture: Sendable {
        public let region, panel, title, newProject, search, start, caption: Rect, rows: [Rect]
    }
    public func fixture(in body: Rect) -> Fixture {
        let button = coarse ? 32.0 : 30.0, panelHeight = coarse ? 225.0 : 223.0
        let region = Rect(body.x, body.y + contentY, body.width, panelHeight + 12 + button),
            panel = Rect(region.x, region.y, region.width, panelHeight),
            inner = max(0, region.width - 26), searchY = panel.y + 13 + button + 12,
            rowsY = searchY + 34 + 12
        let title = Rect(
            panel.x + 13, panel.y + 13 + (button - 24) / 2, min(Self.titleWidth, inner), 24)
        let newProject = Rect(
            panel.x + panel.width - 13 - min(Self.newWidth, inner), panel.y + 13,
            min(Self.newWidth, inner), button)
        let search = Rect(panel.x + 13, searchY, inner, 34)
        let start = Rect(
            region.x + region.width - min(Self.startWidth, region.width),
            region.y + panelHeight + 12, min(Self.startWidth, region.width), button)
        let caption = Rect(
            region.x, region.y + panelHeight + 12 + (button - 16) / 2,
            max(0, region.width - Self.startWidth - 8), 16)
        let rows: [Rect] = (0..<3).map { index in
            let y = rowsY + Double(index) * 35.5 + Double(max(0, index - 1))
            return Rect(panel.x + 13, y, inner, index == 0 ? 35.5 : 36.5)
        }
        return Fixture(
            region: region, panel: panel, title: title, newProject: newProject,
            search: search, start: start, caption: caption, rows: rows)
    }

    public func contentBounds(in body: Rect) -> Rect { fixture(in: body).region }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        let g = fixture(in: body), overlap = g.region.clipped(to: viewport)
        self.available = available && overlap.width > 0 && overlap.height > 0
        model.prepare(
            in: g.region, targets: ["title": g.title, "new": g.newProject, "search": g.search],
            at: now, available: self.available, reducedMotion: reducedMotion, coarse: coarse)
        drain()
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard now.isFinite, now >= lastTime, available else { return false }
        lastTime = now
        if value == Self.id + ".start" {
            model.go(0, at: now)
            drain()
            return true
        }
        if value == Self.id + ".new" { return true }  // Source has no application handler.
        if value == Self.id + ".dialog", model.ready { return true }
        guard let control = model.control(for: value, prefix: Self.id) else { return false }
        let accepted = model.activate(control, at: now)
        drain()
        return accepted
    }
    @discardableResult public mutating func key(
        _ key: String, editable: Bool = false, at now: Double
    ) -> Bool {
        guard now.isFinite, now >= lastTime, available else { return false }
        lastTime = now
        let handled = model.key(key, editable: editable, at: now)
        drain()
        return handled
    }
    private mutating func drain() { effects += model.takeEffects() }
    public mutating func takeEffects() -> [UIOnboardingTour.Effect] {
        drain()
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    /// Source sets only New project's tabIndex=-1 while step>=0. The dialog
    /// pointer shield must never become a keyboard stop or an outside trap.
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hits.filter {
            !($0.value == Self.id + ".new" && model.step >= 0)
                && !($0.value == Self.id + ".dialog" && $0.accessibility.hidden == true)
        }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body.width == width else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Onboarding tour", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        let g = fixture(in: body), first = list.hits.count
        list.commands.append(.clipRounded(g.region, 8))
        list.commands.append(.rounded(g.panel, 10, .background))
        list.commands.append(.roundedStroke(g.panel, 10, 1, .line))
        list.commands.append(
            .styledText(
                Rect(g.title.x + 4, g.title.y + 2, max(0, g.title.width - 8), 22),
                [StyledTextRun("Projects", .text, style: TextStyle(bold: true))], 14, false))
        func state(_ suffix: String) -> UIControls.State {
            let value = Self.id + "." + suffix
            return focused == value ? .focused : (hovered == value ? .hovered : .normal)
        }
        UIControls.button(
            "New project", in: g.newProject, variant: .primary, state: state("new"),
            action: .choose, value: Self.id + ".new", into: &list)
        list.commands.append(.rounded(g.search, 8, .panel))
        list.commands.append(.roundedStroke(g.search, 8, 1, .line))
        list.commands.append(
            .icon(Rect(g.search.x + 10, g.search.y + 10.5, 13, 13), .search, .muted))
        list.text(
            "Search projects…", g.search.x + 31, g.search.y + 6.5, max(0, g.search.width - 41),
            size: 13, ink: .muted)
        let names = ["Website redesign", "Mobile app", "Brand refresh"],
            times = ["2 h ago", "Yesterday", "3 days ago"],
            colors: [Ink] = [.accent, .syntaxNumber, .success]
        for (i, row) in g.rows.enumerated() {
            if i > 0 {
                list.commands.append(.line(row.x, row.y, row.x + row.width, row.y, 1, .line))
            }
            list.commands.append(.rounded(Rect(row.x + 4, row.y + 13.75, 8, 8), 3, colors[i]))
            list.text(names[i], row.x + 22, row.y + 8, max(0, row.width - 115), size: 13)
            list.commands.append(
                .rightText(
                    Rect(
                        row.x + max(0, row.width - 90), row.y + 9, row.width < 90 ? row.width : 90,
                        18), times[i], 12, .muted, false))
        }
        list.text(
            "3 steps · about 20 seconds", g.caption.x, g.caption.y, g.caption.width, size: 12,
            ink: .muted)
        UIControls.button(
            "Start tour", in: g.start, state: state("start"), action: .choose,
            value: Self.id + ".start", into: &list)
        model.draw(id: Self.id, in: g.region, focused: focused, hovered: hovered, into: &list)
        list.commands.append(.unclip)
        // Local overflow clips both the spotlight shadow and all tooltip hits.
        for i in first..<list.hits.count {
            list.hits[i].rect = list.hits[i].rect.clipped(to: g.region)
            if list.hits[i].rect.width <= 0 || list.hits[i].rect.height <= 0 {
                list.hits[i].accessibility.hidden = true
            }
        }
    }
}
