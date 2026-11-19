import StingRender
import Foundation
import OneShotUI
import CoreText

public struct UILibraryAdvancedTabPanel: Sendable {
    public let title, detail: String
    public private(set) var digest: Bool?
    public private(set) var lines: [String] = [], digestLines: [String] = []
    public private(set) var layoutRevision = 0
    private var preparedWidth = -1.0, changedAt: Double?, clock = 0.0, visible = false,
        reduced = false
    private var switchMotion: ControlSpring
    public init(title: String, detail: String, digest: Bool? = nil) {
        self.title = title
        self.detail = detail
        self.digest = digest
        switchMotion = ControlSpring(
            digest == true ? 1 : 0, style: .init(response: 0.4, damping: 0.8))
    }
    public var isAnimating: Bool { visible && !reduced && changedAt != nil }
    public var switchPosition: Double { switchMotion.value }
    public var height: Double {
        20 + 8 + Double(max(1, lines.count)) * 20
            + (digest == nil ? 0 : 8 + max(40, Double(digestLines.count) * 20))
    }
    public mutating func prepare(width: Double) {
        guard width.isFinite, width >= 0, width != preparedWidth else { return }
        preparedWidth = width
        lines = TextTypography.chunks(detail, width: max(1, width), size: 13, mono: false).map(
            \.text)
        digestLines = TextTypography.chunks(
            "Weekly digest", width: max(1, width - 52), size: 13, mono: false
        ).map(\.text)
        layoutRevision += 1
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard now.isFinite, now >= clock else { return }
        clock = now
        self.visible = visible
        reduced = reducedMotion
        if !visible || reducedMotion || changedAt.map({ now - $0 >= 0.4 }) == true {
            switchMotion.retarget(digest == true ? 1 : 0, at: now, reducedMotion: true)
            changedAt = nil
        } else {
            switchMotion.advance(to: now)
        }
    }
    public mutating func toggle(at now: Double) {
        guard now.isFinite, now >= clock, let on = digest else { return }
        advance(at: now, visible: visible, reducedMotion: reduced)
        digest = !on
        switchMotion.retarget(on ? 0 : 1, at: now, reducedMotion: reduced || !visible)
        changedAt = visible && !reduced ? now : nil
    }
}
/// Source fixture owner, separate from the reusable navigation/panel ownership.
/// It uses production UITab records/TabPlacement/UITabStripLayout and UITabs.draw.
public struct UILibraryAdvancedTabsState: Sendable {
    public static let settings = [
        UITab("Profile", "Profile", closable: false),
        UITab("Notifications", "Notifications", closable: false),
        UITab("Billing", "Billing", closable: false),
        UITab("Security", "Security", closable: false),
    ]
    public static let projects = [
        "Overview", "Activity", "Deployments", "Logs", "Analytics", "Domains", "Integrations",
        "Storage", "Settings",
    ].map { UITab($0, $0, closable: false) }
    public static let details = [
        "Profile": "Name, photo and the email people see.",
        "Notifications": "Choose what reaches your inbox and your phone.",
        "Billing": "Pro plan · renews 1 Dec · Visa •••• 4242",
        "Security": "Two-factor on. 2 active sessions.",
    ]
    public static let summary =
        "Built from parts: a vertical list with lazy panels (↑ ↓), and a list too long for the card that scrolls with edge fades and keeps the selected tab in view."
    public struct Layout: Sendable {
        public var settingsList, settingsPanel, projectsList, projectsPanel: Rect
        public var height: Double
    }
    public var settings = UITabNavigation(
        ids: Self.settings.map(\.id), selectedID: "Profile",
        orientation: TabPlacement.vertical.sourceTabOrientation)
    public var projects = UITabNavigation(
        ids: Self.projects.map(\.id), selectedID: "Deployments",
        orientation: TabPlacement.horizontal.sourceTabOrientation)
    public private(set) var settingPanels = UITabPanels<UILibraryAdvancedTabPanel>(policy: .lazy),
        projectPanels = UITabPanels<UILibraryAdvancedTabPanel>()
    public private(set) var descriptionLines: [String] = [], bodyOffset = 76.0, layoutRevision = 0,
        lastTime = 0.0
    private var layout: Layout?, preparedWidth = -1.0, preparedViewport = -1.0, coarse = false,
        visible = false, reduced = false
    private var settingsExtent = 34.0, projectExtent = 110.0, listHeight = 136.0,
        projectHeight = 36.0
    public init() { synchronizePanels() }
    public var isAnimating: Bool {
        settings.isAnimating || projects.isAnimating
            || settingPanels.visibleID.flatMap { settingPanels.value(for: $0) }?.isAnimating == true
    }
    public var nextDeadline: Double? { nil }
    public var contentHeight: Double { bodyOffset + (layout?.height ?? 240) + 20 }
    public var focusOrder: [String] {
        var result: [String] = []
        if let id = settings.tabStopID { result.append("navigation.advanced.settings.tab." + id) }
        if settings.selectedID == "Notifications" {
            result.append("navigation.advanced.settings.digest")
        }
        if let id = projects.tabStopID { result.append("navigation.advanced.projects.tab." + id) }
        return result
    }
    /// Keyboard-only copies retain the selected tab stop even when horizontal
    /// scrolling leaves its raw AX record outside the pointer viewport.
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        let stops = Set(focusOrder.filter { $0.contains(".tab.") })
        return hits.map { original in
            guard stops.contains(original.value), original.accessibilityRole == .tab,
                original.accessibilityEnabled != false
            else { return original }
            var stop = original
            stop.accessibilityOnly = false
            stop.accessibilityRole = .button
            stop.keyboardID = original.value
            return stop
        }
    }
    /// External Tab entry focuses the selected trigger and invokes its native
    /// reveal behavior without selecting or mounting another panel.
    public mutating func focusNavigationTarget(_ value: String, at now: Double) {
        guard now.isFinite, now >= lastTime, focusOrder.contains(value) else { return }
        let settingsPrefix = "navigation.advanced.settings.tab.",
            projectsPrefix = "navigation.advanced.projects.tab."
        if value.hasPrefix(settingsPrefix) {
            lastTime = now
            settings.focus(String(value.dropFirst(settingsPrefix.count)))
            settings.revealSelected(at: now)
            settings.revealFocused(at: now)
        } else if value.hasPrefix(projectsPrefix) {
            lastTime = now
            projects.focus(String(value.dropFirst(projectsPrefix.count)))
            projects.revealSelected(at: now)
            projects.revealFocused(at: now)
        }
    }
    private mutating func synchronizePanels() {
        settingPanels.synchronize(ids: Self.settings.map(\.id), selectedID: settings.selectedID) {
            id in
            .init(
                title: id, detail: Self.details[id] ?? "",
                digest: id == "Notifications" ? true : nil)
        }
        projectPanels.synchronize(ids: Self.projects.map(\.id), selectedID: projects.selectedID) {
            id in .init(title: id, detail: id + " for Website redesign.")
        }
    }
    public mutating func prepare(
        width: Double, viewportWidth: Double, coarse: Bool = false, at now: Double, visible: Bool,
        reducedMotion: Bool
    ) {
        guard [width, viewportWidth, now].allSatisfy(\.isFinite), width >= 0, viewportWidth >= 0,
            now >= lastTime
        else { return }
        lastTime = now
        self.visible = visible
        reduced = reducedMotion
        settings.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        projects.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        synchronizePanels()
        let geometryChanged =
            width != preparedWidth || viewportWidth != preparedViewport || coarse != self.coarse
        if geometryChanged {
            preparedWidth = width
            preparedViewport = viewportWidth
            self.coarse = coarse
            descriptionLines = TextTypography.chunks(
                Self.summary, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            bodyOffset = 44 + Double(descriptionLines.count) * 16 + 16
            settingsExtent = coarse ? 42 : 34
            listHeight = Double(Self.settings.count) * settingsExtent
            projectHeight = coarse ? 42 : 36
            projectExtent =
                Self.projects.map { tab in
                    let line = CTLineCreateWithAttributedString(
                        TextTypography.attributed([StyledTextRun(tab.title, .text)], size: 11))
                    return ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + 28
                }.max() ?? 110
        }
        let labelWidth = min(width, viewportWidth <= 400 ? 120.0 : 150.0),
            panelWidth = max(0, width - labelWidth - 20)
        for id in settingPanels.mountedIDs {
            _ = settingPanels.update(id) { panel in
                if id == settings.selectedID { panel.prepare(width: panelWidth) }
                panel.advance(
                    at: now, visible: visible && id == settings.selectedID,
                    reducedMotion: reducedMotion)
            }
        }
        if let id = projectPanels.visibleID {
            _ = projectPanels.update(id) { $0.prepare(width: width) }
        }
        let
            vertical = UITabStripLayout(
                scrolling: Rect(0, 0, labelWidth, listHeight), count: Self.settings.count,
                vertical: true, preferredExtent: settingsExtent),
            horizontal = UITabStripLayout(
                scrolling: Rect(0, 0, width, projectHeight), count: Self.projects.count,
                preferredExtent: projectExtent)
        settings.prepare(
            frames: Self.settings.indices.map { vertical.row($0) },
            viewportLength: vertical.viewport.height, at: now)
        projects.prepare(
            frames: Self.projects.indices.map { horizontal.row($0) },
            viewportLength: horizontal.viewport.width, at: now)
        let
            verticalHeight = max(
                listHeight,
                settingPanels.visibleID.flatMap { settingPanels.value(for: $0) }?.height ?? 0),
            projectY = verticalHeight + 12,
            projectPanelHeight =
                Double(
                    max(
                        1,
                        projectPanels.visibleID.flatMap { projectPanels.value(for: $0) }?.lines
                            .count ?? 1)) * 20
        let next = Layout(
            settingsList: Rect(0, 0, labelWidth, listHeight),
            settingsPanel: Rect(labelWidth + 20, 0, panelWidth, verticalHeight),
            projectsList: Rect(0, projectY, width, projectHeight),
            projectsPanel: Rect(0, projectY + projectHeight + 12, width, projectPanelHeight),
            height: projectY + projectHeight + 12 + projectPanelHeight)
        if geometryChanged || layout?.height != next.height
            || layout?.settingsPanel.width != next.settingsPanel.width
        {
            layoutRevision += 1
        }
        layout = next
    }
    @discardableResult public mutating func select(
        _ id: String, settings isSettings: Bool, at now: Double
    ) -> Bool {
        guard now.isFinite, now >= lastTime else { return false }
        lastTime = now
        let changed = isSettings ? settings.select(id, at: now) : projects.select(id, at: now)
        synchronizePanels()
        return changed
    }
    @discardableResult public mutating func key(
        _ key: UITabNavigation.Key, settings isSettings: Bool, at now: Double, alt: Bool = false,
        control: Bool = false, meta: Bool = false
    ) -> Bool {
        guard now.isFinite, now >= lastTime else { return false }
        lastTime = now
        let handled =
            isSettings
            ? settings.key(key, at: now, alt: alt, control: control, meta: meta)
            : projects.key(key, at: now, alt: alt, control: control, meta: meta)
        synchronizePanels()
        return handled
    }
    public mutating func toggleDigest(at now: Double) {
        guard now.isFinite, now >= lastTime, settings.selectedID == "Notifications" else { return }
        lastTime = now
        _ = settingPanels.update("Notifications") { $0.toggle(at: now) }
    }
    public func geometry(in rect: Rect) -> Layout? {
        guard var g = layout, rect.width == preparedWidth else { return nil }
        func shift(_ r: Rect) -> Rect { Rect(rect.x + r.x, rect.y + r.y, r.width, r.height) }
        g.settingsList = shift(g.settingsList)
        g.settingsPanel = shift(g.settingsPanel)
        g.projectsList = shift(g.projectsList)
        g.projectsPanel = shift(g.projectsPanel)
        return g
    }
    public func draw(
        in rect: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard let g = geometry(in: rect), rect.width > 0, rect.height > 0 else { return }
        let first = list.hits.count
        list.commands.append(.clip(rect))
        let
            vertical = UITabStripLayout(
                scrolling: g.settingsList, count: Self.settings.count, vertical: true,
                preferredExtent: settingsExtent, scroll: settings.scrollOffset),
            horizontal = UITabStripLayout(
                scrolling: g.projectsList, count: Self.projects.count,
                preferredExtent: projectExtent, scroll: projects.scrollOffset)
        var settingsRoot = HitRegion(
            Rect(rect.x, rect.y, rect.width, max(g.settingsList.height, g.settingsPanel.height)),
            .choose, "navigation.advanced.settings.root", accessibilityLabel: "Settings tabs",
            accessibilityRole: .group)
        settingsRoot.accessibilityOnly = true
        list.hits.append(settingsRoot)
        UITabs.drawAdvanced(
            Self.settings, navigation: settings, layout: vertical,
            id: "navigation.advanced.settings", label: "Settings",
            parentID: "navigation.advanced.settings.root",
            icons: [
                "Profile": .profile, "Notifications": .icon(.bell), "Billing": .billing,
                "Security": .icon(.shield),
            ],
            hoveredID: hovered.flatMap { value in
                Self.settings.first(where: { tab in
                    "navigation.advanced.settings.tab." + tab.id == value
                })?.id
            },
            focusedID: focused.flatMap { value in
                Self.settings.first(where: { tab in
                    "navigation.advanced.settings.tab." + tab.id == value
                })?.id
            }, into: &list)
        if let id = settingPanels.visibleID, let panel = settingPanels.value(for: id) {
            var group = HitRegion(
                g.settingsPanel, .choose, "navigation.advanced.settings.panel." + id,
                accessibilityLabel: panel.title + ". " + panel.detail, accessibilityRole: .group)
            group.accessibilityOnly = true
            group.accessibilityParentID = "navigation.advanced.settings.root"
            list.hits.append(group)
            let alpha = settings.panelOpacity, dy = settings.panelY
            list.commands.append(
                .styledText(
                    Rect(g.settingsPanel.x, g.settingsPanel.y + dy, g.settingsPanel.width, 20),
                    [
                        StyledTextRun(
                            panel.title, .text.opacity(alpha), style: TextStyle(bold: true))
                    ], 14, false))
            for (i, line) in panel.lines.enumerated() {
                list.text(
                    line, g.settingsPanel.x, g.settingsPanel.y + 28 + Double(i) * 20 + dy,
                    g.settingsPanel.width, size: 13, ink: .muted.opacity(alpha))
            }
            if let on = panel.digest {
                let value = "navigation.advanced.settings.digest",
                    row = Rect(
                        g.settingsPanel.x,
                        g.settingsPanel.y + 28 + Double(panel.lines.count) * 20 + 8 + dy,
                        g.settingsPanel.width, max(40, Double(panel.digestLines.count) * 20))
                var toggle = DisplayList(width: list.width, height: list.height)
                UIControls.toggle(
                    "", on: on, in: row, state: focused == value ? .focused : .normal,
                    position: panel.switchPosition, action: .choose, value: value, into: &toggle)
                for (i, line) in panel.digestLines.enumerated() {
                    toggle.text(
                        line, row.x,
                        row.y + (row.height - Double(panel.digestLines.count) * 20) / 2 + Double(i)
                            * 20, max(0, row.width - 52), size: 13)
                }
                for i in toggle.hits.indices {
                    toggle.hits[i].accessibilityLabel = "Weekly digest, " + (on ? "On" : "Off")
                    toggle.hits[i].accessibilityRole = .checkbox
                    toggle.hits[i].accessibilityChecked = on
                    toggle.hits[i].accessibilityParentID =
                        "navigation.advanced.settings.panel." + id
                }
                UIFeedbackDrawing.append(
                    DrawingList<HitAction>(commandsFrom: toggle), opacity: alpha, clip: rect,
                    into: &list)
            }
        }
        var projectsRoot = HitRegion(
            Rect(
                g.projectsList.x, g.projectsList.y, g.projectsList.width,
                g.projectsList.height + 12 + g.projectsPanel.height), .choose,
            "navigation.advanced.projects.root", accessibilityLabel: "Project tabs",
            accessibilityRole: .group)
        projectsRoot.accessibilityOnly = true
        list.hits.append(projectsRoot)
        UITabs.drawAdvanced(
            Self.projects, navigation: projects, layout: horizontal,
            id: "navigation.advanced.projects", label: "Project views",
            parentID: "navigation.advanced.projects.root",
            hoveredID: hovered.flatMap { value in
                Self.projects.first(where: { tab in
                    "navigation.advanced.projects.tab." + tab.id == value
                })?.id
            },
            focusedID: focused.flatMap { value in
                Self.projects.first(where: { tab in
                    "navigation.advanced.projects.tab." + tab.id == value
                })?.id
            }, into: &list)
        if let id = projectPanels.visibleID, let panel = projectPanels.value(for: id) {
            var group = HitRegion(
                g.projectsPanel, .choose, "navigation.advanced.projects.panel." + id,
                accessibilityLabel: panel.detail, accessibilityRole: .group)
            group.accessibilityOnly = true
            group.accessibilityParentID = "navigation.advanced.projects.root"
            list.hits.append(group)
            for (i, line) in panel.lines.enumerated() {
                list.text(
                    line, g.projectsPanel.x, g.projectsPanel.y + Double(i) * 20 + projects.panelY,
                    g.projectsPanel.width, size: 13, ink: .muted.opacity(projects.panelOpacity))
            }
        }
        list.commands.append(.unclip)
        for i in first..<list.hits.count {
            var r = list.hits[i].rect.clipped(to: rect)
            r.x = min(rect.x + rect.width, max(rect.x, r.x))
            r.y = min(rect.y + rect.height, max(rect.y, r.y))
            list.hits[i].rect = r
        }
    }
}
private extension DrawingList where Action == HitAction {
    init(commandsFrom list: DisplayList) {
        self.init(width: list.width, height: list.height)
        commands = list.commands
        hits = list.hits
    }
}
public extension UILibrary {
    static func advancedTabsCardHeight(state: UILibraryState) -> Double {
        state.advancedTabs.contentHeight
    }
    static func advancedTabsBody(width: Double, scroll: Double = 0, state: UILibraryState) -> Rect {
        let frame = card(115, width: width, scroll: scroll)
        return Rect(
            frame.x + 20, frame.y + state.advancedTabs.bodyOffset, max(0, frame.width - 40),
            max(0, frame.height - state.advancedTabs.bodyOffset - 20))
    }
    static func advancedTabsExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, w = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, w, 23),
                [
                    StyledTextRun(
                        "Tabs · vertical and overflow", .text, style: TextStyle(bold: true))
                ], 14, false))
        for (i, line) in state.advancedTabs.descriptionLines.enumerated() {
            list.text(line, x, card.y + 44 + Double(i) * 16, w, size: 11, ink: .muted)
        }
        state.advancedTabs.draw(
            in: Rect(
                x, card.y + state.advancedTabs.bodyOffset, w,
                max(0, card.height - state.advancedTabs.bodyOffset - 20)),
            focused: state.focusedValue, hovered: state.hoveredValue, into: &list)
    }
}
