import StingRender
import Foundation
import OneShotUI

/// Gallery host for the independent timeline primitives. All data mutation lives here.
/// Event IDs are stable, and drawing never changes owner state.
public struct UILibraryTimelineViews: Sendable {
    public enum Tab: String, CaseIterable, Sendable {
        case lanes, ribbon, journal, linkedChart
        public var title: String {
            switch self {
            case .lanes: "Lanes"
            case .ribbon: "Ribbon"
            case .journal: "Journal"
            case .linkedChart: "Chart + log"
            }
        }
    }
    public struct Geometry: Sendable {
        public var tabs, content, status, undo: Rect
    }
    public static let id = "timeline.views"
    public private(set) var tab: Tab = .lanes, link = UITimelineLink()
    public private(set) var tags: [UITimeTag], kinds: [UITimeTagKind]
    public private(set) var lanes: UISwimlanes, ribbon: UIStateRibbon, journal: UITagJournal,
        linkedChart: UIChartWithJournal
    public private(set) var feedback = "Select an event, or use the journal to review the log."
    public private(set) var lastTime = 0.0, available = false
    private let stateIDs, barIDs: Set<String>
    private var deleted: (tag: UITimeTag, index: Int)?
    private var chartFocusedID: String?
    private var lastLaneActive: String?, hasLaneActive = false
    public var canUndo: Bool { deleted != nil }
    public var isAnimating: Bool {
        guard available else { return false }
        switch tab {
        case .lanes: return lanes.isAnimating
        case .ribbon: return ribbon.isAnimating
        case .journal: return journal.isAnimating
        case .linkedChart: return linkedChart.isAnimating
        }
    }
    public var nextDeadline: Double? {
        guard available else { return nil }
        switch tab {
        case .lanes: return lanes.nextDeadline
        case .ribbon: return ribbon.nextDeadline
        case .journal: return journal.nextDeadline
        case .linkedChart: return linkedChart.nextDeadline
        }
    }
    public var selectedTabID: String { Self.id + ".tab." + tab.rawValue }
    public var contentFocusID: String {
        Self.id + "." + (tab == .linkedChart ? "linked.journal" : tab.rawValue)
    }
    public static func height(width: Double) -> Double { 48 + 220 + 76 }
    public init() {
        self.init(
            tags: Self.fixtureTags, kinds: Self.fixtureKinds, start: Self.fixtureStart,
            end: Self.fixtureStart + 7200, stateIDs: ["phase.plan", "phase.review", "phase.ship"],
            barIDs: ["queue.window"])
    }
    /// Custom kinds, identifiers and range also drive the supplied chart annotations.
    public init(
        tags: [UITimeTag], kinds: [UITimeTagKind], start: Double, end: Double,
        stateIDs: Set<String> = [], barIDs: Set<String> = []
    ) {
        self.tags = tags
        self.kinds = kinds
        self.stateIDs = stateIDs
        self.barIDs = barIDs
        var lo = UISwimlanes.Options()
        lo.maxLanes = 5
        lo.label = "Release workflow lanes"
        lanes = UISwimlanes(tags: tags, kinds: kinds, start: start, end: end, options: lo)
        ribbon = UIStateRibbon(
            states: tags.filter { stateIDs.contains($0.id) },
            pins: tags.filter { !stateIDs.contains($0.id) && !barIDs.contains($0.id) },
            bars: tags.filter { barIDs.contains($0.id) }, kinds: kinds, start: start, end: end)
        var jo = UITagJournal.Options()
        jo.height = 220
        jo.maxHeight = 220
        jo.groupByHour = true
        jo.edit = true
        jo.delete = true
        jo.label = "Release workflow journal"
        journal = UITagJournal(tags: tags, kinds: kinds, options: jo)
        linkedChart = UIChartWithJournal(tags: tags, kinds: kinds, height: 220, journalOptions: jo)
    }
    public func geometry(in rect: Rect) -> Geometry {
        let contentHeight = min(max(0, rect.height - 124), 220)
        let tabs = Rect(rect.x, rect.y, max(0, rect.width), 32),
            content = Rect(rect.x, rect.y + 48, max(0, rect.width), contentHeight)
        let y = content.y + content.height + 10,
            undoWidth = canUndo ? min(76, max(0, rect.width)) : 0
        return Geometry(
            tabs: tabs, content: content,
            status: Rect(rect.x, y, max(0, rect.width - undoWidth), 42),
            undo: Rect(rect.x + max(0, rect.width - undoWidth), y, undoWidth, 32))
    }
    public mutating func prepare(
        in rect: Rect, at now: Double, visible: Bool, reducedMotion: Bool = false,
        coarse: Bool = false
    ) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        available = visible
        if !visible { link.pointerLeave() }
        linkedChart.height = rect.width < 640 ? 100 : 220
        linkedChart.journal.options.height = linkedChart.height
        journal.options.coarse = coarse
        linkedChart.journal.options.coarse = coarse
        journal.prepare()
        linkedChart.journal.prepare()
        lanes.prepare(in: geometry(in: rect).content)
        synchronize(in: rect)
        let content = geometry(in: rect).content
        let contentVisible =
            visible && [content.x, content.y, content.width, content.height].allSatisfy(\.isFinite)
            && content.width > 0 && content.height > 0
        lanes.advance(
            in: content, link: link, at: now, visible: contentVisible && tab == .lanes,
            reducedMotion: reducedMotion)
        journal.advance(
            link: link, at: now, visible: contentVisible && tab == .journal,
            reducedMotion: reducedMotion)
        linkedChart.advance(
            in: content, at: now, visible: contentVisible && tab == .linkedChart,
            reducedMotion: reducedMotion)
        ribbon.prepare(
            width: content.width, link: link, at: now, visible: contentVisible && tab == .ribbon,
            reducedMotion: reducedMotion)
    }
    private mutating func synchronize(in rect: Rect) {
        let content = geometry(in: rect).content
        if tab == .lanes && (!hasLaneActive || lastLaneActive != link.activeID) {
            lanes.followActive(in: content, link: &link)
            lastLaneActive = link.activeID
            hasLaneActive = true
        }
        if tab == .journal { journal.synchronize(in: content, link: &link) }
        linkedChart.link = link
        if tab == .linkedChart {
            linkedChart.synchronize(in: content)
            link = linkedChart.link
        }
    }
    private mutating func updateData() {
        lanes.tags = tags
        journal.tags = tags
        linkedChart.journal.tags = tags
        ribbon.states = tags.filter { stateIDs.contains($0.id) }
        ribbon.bars = tags.filter { barIDs.contains($0.id) }
        ribbon.pins = tags.filter { !stateIDs.contains($0.id) && !barIDs.contains($0.id) }
        hasLaneActive = false
        linkedChart.link = link
    }
    private mutating func apply(_ effect: UITimelineLink.Effect) {
        switch effect {
        case .none: break
        case .selected(let id):
            if let tag = tags.first(where: { $0.id == id }) {
                feedback = "Selected “\(tag.label)”."
            }
        case .edit(let id):
            if let tag = tags.first(where: { $0.id == id }) {
                feedback = "Edit “\(tag.label)” · This is where your edit form opens."
            }
        case .deleted(let id):
            guard let index = tags.firstIndex(where: { $0.id == id }) else { return }
            let tag = tags.remove(at: index)
            deleted = (tag, index)
            feedback = "Deleted “\(tag.label)”. Undo restores it across all four views."
            if link.activeID == id { link.activate(nil) }
            updateData()
        }
    }
    @discardableResult public mutating func action(_ fullID: String, in rect: Rect, at now: Double)
        -> UITimelineLink.Effect
    {
        guard available, now.isFinite, now >= lastTime else { return .none }
        lastTime = now
        let prefix = Self.id + "."
        guard fullID.hasPrefix(prefix) else { return .none }
        let value = String(fullID.dropFirst(prefix.count))
        if value.hasPrefix("tab."), let next = Tab(rawValue: String(value.dropFirst(4))) {
            tab = next
            synchronize(in: rect)
            return .none
        }
        if value == "undo", let entry = deleted {
            tags.insert(entry.tag, at: min(entry.index, tags.count))
            deleted = nil
            link.activate(entry.tag.id, via: .tap)
            feedback = "Restored “\(entry.tag.label)”."
            updateData()
            synchronize(in: rect)
            return .none
        }
        let effect: UITimelineLink.Effect
        if tab == .lanes, value.hasPrefix("lanes.") {
            effect = lanes.action(String(value.dropFirst(6)), link: &link)
        } else if tab == .ribbon, value.hasPrefix("ribbon.") {
            effect = ribbon.action(String(value.dropFirst(7)), link: &link)
        } else if tab == .journal, value.hasPrefix("journal.") {
            effect = journal.action(String(value.dropFirst(8)), link: &link)
        } else if tab == .linkedChart, value.hasPrefix("linked.journal.") {
            effect = linkedChart.journal.action(String(value.dropFirst(15)), link: &link)
        } else if tab == .linkedChart, value.hasPrefix("chart.tag.") {
            let id = String(value.dropFirst(10))
            guard tags.contains(where: { $0.id == id }) else { return .none }
            chartFocusedID = id
            effect = link.select(id)
        } else {
            return .none
        }
        apply(effect)
        synchronize(in: rect)
        return effect
    }
    /// Tab focus stays on the selected tab; content navigation retains its native group focus.
    @discardableResult public mutating func key(
        _ key: UITimelineLink.Key, focused: String?, in rect: Rect
    ) -> UITimelineLink.Effect {
        guard available, let focused, focused.hasPrefix(Self.id + ".") else { return .none }
        if focused.hasPrefix(Self.id + ".tab.") {
            guard let index = Tab.allCases.firstIndex(of: tab) else { return .none }
            let next: Int
            switch key {
            case .left: next = (index + 3) % 4
            case .right: next = (index + 1) % 4
            case .home: next = 0
            case .end: next = 3
            default: return .none
            }
            tab = Tab.allCases[next]
            synchronize(in: rect)
            return .none
        }
        let content = geometry(in: rect).content, effect: UITimelineLink.Effect
        if tab == .lanes, focused.hasPrefix(Self.id + ".lanes") {
            effect = lanes.key(key, in: content, link: &link)
        } else if tab == .ribbon, focused.hasPrefix(Self.id + ".ribbon") {
            effect = ribbon.key(key, width: content.width, link: &link)
        } else if tab == .journal,
            (focused == Self.id + ".journal" || focused.hasPrefix(Self.id + ".journal.tag."))
        {
            effect = journal.key(key, in: content, link: &link)
        } else if tab == .linkedChart,
            (focused == Self.id + ".linked.journal"
                || focused.hasPrefix(Self.id + ".linked.journal.tag."))
        {
            effect = linkedChart.journal.key(
                key, in: linkedChart.geometry(in: content).journal, link: &link)
        } else if tab == .linkedChart, focused.hasPrefix(Self.id + ".chart") {
            // A chart is a single chronological roving stop; the chart callback uses these same tags.
            var navigation = UITagJournal(tags: tags, kinds: kinds)
            if let origin = chartFocusedID ?? link.activeID {
                _ = navigation.action("tag." + origin, link: &link)
            }
            let chartKey: UITimelineLink.Key = key == .left ? .up : (key == .right ? .down : key)
            effect = navigation.key(chartKey, in: content, link: &link)
            chartFocusedID = link.activeID
        } else {
            return .none
        }
        apply(effect)
        synchronize(in: rect)
        return effect
    }
    private func tagID(in fullID: String) -> String? {
        for prefix in [
            "lanes.inspect.tag.", "lanes.tag.", "ribbon.inspect.tag.", "ribbon.tag.",
            "journal.tag.", "linked.journal.tag.", "chart.tag.",
        ] {
            let full = Self.id + "." + prefix
            if fullID.hasPrefix(full) {
                let id = String(fullID.dropFirst(full.count))
                return tags.contains { $0.id == id } ? id : nil
            }
        }
        return nil
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hits.filter { tagID(in: $0.value) == nil }
    }
    public mutating func hover(_ fullID: String?, x: Double, y: Double) {
        guard available else { return }
        link.pointerMoved(x: x, y: y)
        if let fullID, let id = tagID(in: fullID) { link.hover(id) } else { link.pointerLeave() }
    }
    public mutating func pointerLeave() { link.pointerLeave() }
    public mutating func focusChanged(from old: String?, to next: String?) {
        if old?.hasPrefix(Self.id + ".") == true, next?.hasPrefix(Self.id + ".") != true {
            link.blur()
        }
        if let next, let id = tagID(in: next) {
            if next.hasPrefix(Self.id + ".journal.") {
                journal.focus(id, link: &link)
            } else if next.hasPrefix(Self.id + ".linked.journal.") {
                linkedChart.journal.focus(id, link: &link)
            } else if next.hasPrefix(Self.id + ".lanes.") {
                lanes.focus(id, link: &link)
            } else if next.hasPrefix(Self.id + ".ribbon.") {
                ribbon.focus(id, link: &link)
            } else {
                link.activate(id, via: .focus)
                link.guardHover()
            }
            if next.hasPrefix(Self.id + ".chart.") { chartFocusedID = id }
        }
    }
    public mutating func clearOutside() { link.clearOutside() }
    /// Positive deltas move down. Always pass the returned delta to the gallery exactly once.
    @discardableResult public mutating func scroll(
        by delta: Double, atX x: Double, y: Double, in rect: Rect
    ) -> Double {
        guard available, delta.isFinite else { return delta }
        let content = geometry(in: rect).content
        if tab == .lanes, lanes.layout(in: content).viewport.contains(x, y) {
            return lanes.scroll(by: delta, in: content, link: &link)
        }
        if tab == .journal, journal.layout(in: content).viewport.contains(x, y) {
            return journal.scroll(by: delta, in: content, link: &link)
        }
        if tab == .linkedChart {
            let journalRect = linkedChart.geometry(in: content).journal
            if linkedChart.journal.layout(in: journalRect).viewport.contains(x, y) {
                return linkedChart.journal.scroll(by: delta, in: journalRect, link: &link)
            }
        }
        return delta
    }
    /// Hosts use this after pointer activation; edit/delete retain the journal's group stop.
    public func focusTarget(after fullID: String) -> String? {
        guard fullID.hasPrefix(Self.id + ".") else { return nil }
        if fullID.hasPrefix(Self.id + ".tab.") { return selectedTabID }
        if fullID.hasPrefix(Self.id + ".chart.") { return Self.id + ".chart" }
        return contentFocusID
    }
    public func draw(
        in rect: Rect, focused: String? = nil, coarse: Bool = false, into list: inout DisplayList
    ) {
        let firstHit = list.hits.count
        defer { if !available { list.hits.removeSubrange(firstHit..<list.hits.count) } }
        let g = geometry(in: rect),
            tabs = Tab.allCases.map {
                UITab(Self.id + ".tab." + $0.rawValue, $0.title, closable: false)
            }
        let layout = UITabStripLayout(
            scrolling: g.tabs, count: tabs.count, preferredExtent: g.tabs.width / 4)
        UITabs.draw(
            tabs, selectedID: selectedTabID, layout: layout, focusedID: focused,
            selectAction: .tabSelect, closeAction: .tabClose, overflowAction: .tabList, into: &list)
        switch tab {
        case .lanes:
            lanes.draw(
                id: Self.id + ".lanes", in: g.content, link: link, focused: focused, coarse: coarse,
                into: &list)
        case .ribbon:
            ribbon.draw(
                id: Self.id + ".ribbon", in: g.content, link: link, focused: focused,
                coarse: coarse, into: &list)
        case .journal:
            journal.draw(
                id: Self.id + ".journal", in: g.content, link: link, focused: focused, into: &list)
        case .linkedChart:
            // Composition's callback API is mutating. A local value keeps root rendering pure.
            var composition = linkedChart
            composition.link = link
            composition.draw(id: Self.id + ".linked", in: g.content, focused: focused, into: &list)
            { chart, active, buffer in
                drawChart(in: chart, link: active, focused: focused, coarse: coarse, into: &buffer)
            }
        }
        list.commands.append(.clip(g.status))
        for (i, line) in TextTypography.chunks(
            feedback, width: max(1, g.status.width - 8), size: 10, mono: false
        ).prefix(2).enumerated() {
            list.text(
                line.text, g.status.x, g.status.y + Double(i) * 14, max(0, g.status.width - 8),
                size: 10, ink: .muted)
        }
        list.commands.append(.unclip)
        if canUndo {
            list.commands.append(.rounded(g.undo, 5, .raised))
            list.commands.append(.centerText(g.undo, "Undo", 11, .text, false))
            list.hits.append(
                HitRegion(
                    g.undo, .choose, Self.id + ".undo",
                    accessibility: .init(
                        label: "Undo deletion",
                        role: .button)))
        }
        list.text(
            "Arrows: navigate · Enter: select · Wheel: scroll", rect.x, g.status.y + 46, rect.width,
            size: 9, ink: .muted)
    }
    private func drawChart(
        in rect: Rect, link: UITimelineLink, focused: String?, coarse: Bool,
        into list: inout DisplayList
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let groupID = Self.id + ".chart",
            plot = Rect(rect.x + 24, rect.y + 30, max(0, rect.width - 36), max(0, rect.height - 58))
        var group = HitRegion(
            rect, .choose, groupID,
            accessibility: .init(
                label: "Build throughput with linked workflow annotations",
                role: .group))
        group.accessibility.activeDescendantID = link.activeID.map { groupID + ".tag." + $0 }
        group.accessibility.help = "Left and right move chronologically. Enter selects."
        list.hits.append(group)
        list.commands.append(.clip(rect))
        list.text(
            "Build throughput · release events", rect.x, rect.y, rect.width, size: 11, ink: .muted)
        for row in 0...4 {
            let y = plot.y + Double(row) * plot.height / 4
            list.commands.append(.line(plot.x, y, plot.x + plot.width, y, 1, .line))
        }
        let samples = [0.4, 0.55, 0.43, 0.72, 0.58, 0.82, 0.7, 0.9, 0.65, 0.8, 0.88, 0.76]
        for index in 1..<samples.count {
            let x0 = plot.x + Double(index - 1) / Double(samples.count - 1) * plot.width,
                x1 = plot.x + Double(index) / Double(samples.count - 1) * plot.width
            list.commands.append(
                .line(
                    x0, plot.y + (1 - samples[index - 1]) * plot.height, x1,
                    plot.y + (1 - samples[index]) * plot.height, 2, .accent))
        }
        let annotationRows = plot.height >= 58 ? 3 : (plot.height >= 34 ? 2 : 1)
        for (index, tag) in tags.enumerated() {
            let
                x =
                    plot.x
                    + UITimeTags.x(tag.at, start: lanes.start, end: lanes.end, width: plot.width),
                y = plot.y + plot.height - 10 - Double(index % annotationRows) * 24
            let box = Rect(x - 7, y - 7, 14, 14), kind = kinds.first { $0.id == tag.kind },
                lit = link.activeID == tag.id
            list.commands.append(
                .line(
                    x, plot.y, x, plot.y + plot.height, 1,
                    (kind?.ink ?? .muted).opacity(lit ? 0.8 : 0.2)))
            list.commands.append(.ellipse(box, kind?.ink ?? .muted))
            if lit { list.commands.append(.roundedStroke(box.inset(-3), 8, 2, .text)) }
            let target = (coarse ? box.inset(-11) : box.inset(-3)).clipped(to: rect)
            var hit = HitRegion(
                target, .choose, groupID + ".tag." + tag.id,
                accessibility: .init(label: tag.label + ". " + tag.detail, role: .button))
            hit.keyboardID = groupID + ".tag." + tag.id
            hit.accessibility.parentID = groupID
            hit.accessibility.hidden = !lit
            list.hits.append(hit)
        }
        list.text(
            "Select an event to reveal its journal entry", plot.x, rect.y + rect.height - 18,
            plot.width, size: 10, ink: .muted)
        list.commands.append(.unclip)
        if UIControls.showsFocusOutlines, focused == groupID {
            list.commands.append(.roundedStroke(rect.inset(1), 5, 1.5, .accent))
        }
    }
    public static let fixtureStart = 1_800_000_000.0
    public static let fixtureKinds: [UITimeTagKind] = [
        .init("planning", "Planning", "P", .accent), .init("review", "Review", "R", .syntaxNumber),
        .init("shipping", "Shipping", "S", .success),
        .init("build", "Build", "B", .accent), .init("tests", "Tests", "T", .success),
        .init("checkpoint", "Checkpoint", "C", .muted),
        .init("incident", "Incident", "!", .danger), .init("queue", "Queue", "Q", .syntaxNumber),
    ]
    public static var fixtureTags: [UITimeTag] {
        let s = fixtureStart
        var tags: [UITimeTag] = [
            .init(
                "phase.plan", at: s, end: s + 2400, kind: "planning", label: "Plan release",
                detail: "Scope and ownership"),
            .init(
                "phase.review", at: s + 2400, end: s + 5100, kind: "review",
                label: "Review release", detail: "Two reviewers"),
            .init(
                "phase.ship", at: s + 5100, end: s + 7200, kind: "shipping", label: "Ship release",
                detail: "Staged rollout"),
            .init(
                "queue.window", at: s + 1500, end: s + 3300, kind: "queue", label: "Build queue",
                detail: "Shared runner reserved"),
        ]
        let kinds = ["build", "tests", "checkpoint", "incident"]
        for index in 0..<20 {
            let kind = kinds[index % kinds.count]
            tags.append(
                .init(
                    "event.\(index)", at: s + 120 + Double(index) * 340, kind: kind,
                    label: kind.capitalized + " \(index+1)",
                    detail: "Release candidate \(index/4+1)"))
        }
        return tags
    }
}

public extension UILibrary {
    static func timelineViewsCardHeight(width: Double) -> Double {
        104 + UILibraryTimelineViews.height(width: max(0, contentWidth(width) - inset * 2 - 40))
    }
    static func timelineViewsBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(177, width: width, scroll: scroll)
        return Rect(
            frame.x + 20, frame.y + 84, max(0, frame.width - 40), max(0, frame.height - 104))
    }
    static func timelineViewsExample(
        in card: Rect, owner: UILibraryTimelineViews, focused: String?, coarse: Bool = false,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Timeline views", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Reusable lanes, ribbon, journal and chart linkage.", x, card.y + 44, width, size: 11,
            ink: .muted)
        owner.draw(
            in: Rect(x, card.y + 84, width, max(0, card.height - 104)), focused: focused,
            coarse: coarse, into: &list)
    }
}
