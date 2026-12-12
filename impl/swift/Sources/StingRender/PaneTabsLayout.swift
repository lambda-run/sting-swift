import OneShotUI
import StingProtocol

/// Workspace adaptation of the same tab strip rendered by the UI Library.
public struct PaneTabsLayout: Sendable {
    public let strip, content: Rect
    public let vertical: Bool
    public let tabs: UITabStripLayout
    public var viewport: Rect { tabs.viewport }
    public var maximumScroll: Double { tabs.maximumScroll }
    public var scroll: Double { tabs.scroll }
    public var extent: Double { tabs.extent }
    public static let rowHeight = UISpacing.xl.points - UISpacing.xxs.points
    public static let tabWidth = 160.0
    public init(pane: Pane, content: Rect, scroll: Double? = nil, index: WorkspaceIndex? = nil) {
        vertical = pane.tabPlacement == .vertical
        if pane.tabs.isEmpty {
            strip = Rect(content.x, content.y, 0, 0)
            self.content = content
        } else if vertical {
            let width = min(180, max(0, content.width * 0.34))
            strip = Rect(content.x, content.y, width, content.height)
            self.content = Rect(
                content.x + width, content.y, max(0, content.width - width), content.height)
        } else {
            let surface = Rect(
                content.x, content.y - WorkspaceStyle.paneHeaderHeight, content.width,
                content.height + WorkspaceStyle.paneHeaderHeight)
            strip =
                PaneHeaderLayout(
                    surface: surface,
                    accessoryWidth: PaneHeaderLayout.accessoryWidth(
                        for: pane, surfaceWidth: surface.width),
                    showsPreview: index?.node(pane.resourceID)?.markupFormat != nil
                ).tabs
            self.content = content
        }
        var layout = UITabStripLayout(
            in: strip, count: pane.tabs.count, vertical: vertical,
            preferredExtent: vertical ? Self.rowHeight : Self.tabWidth, scroll: scroll ?? 0)
        if scroll == nil, let active = pane.tabs.firstIndex(where: { $0.id == pane.activeTabID }) {
            layout = UITabStripLayout(
                in: strip, count: pane.tabs.count, vertical: vertical,
                preferredExtent: vertical ? Self.rowHeight : Self.tabWidth,
                scroll: layout.revealing(active))
        }
        tabs = layout
    }
    public func tabRect(_ index: Int) -> Rect { tabs.row(index) }
    public func revealing(_ index: Int) -> Double { tabs.revealing(index) }
    public func draw(
        pane: Pane, index: WorkspaceIndex, selectionPosition: Double? = nil,
        hoveredID: String? = nil, into list: inout DisplayList
    ) {
        let entries = pane.tabs.map { UITab($0.id, $0.title(in: index), preview: $0.isPreview) }
        let first = list.hits.count
        UITabs.draw(
            entries, selectedID: pane.activeTabID, layout: tabs,
            selectionPosition: selectionPosition, hoveredID: hoveredID,
            selectAction: .tabSelect, closeAction: .tabClose, overflowAction: .tabList, into: &list)
        // Encode dispatch targets only for controls that survived virtualization.
        for i in first..<list.hits.count {
            let item = list.hits[i].action == .tabList ? "" : list.hits[i].value
            list.hits[i].value = PaneControlTarget(pane.id, item).encoded
        }
        if vertical, strip.width > 0 {
            list.commands.append(
                .line(
                    strip.x + strip.width, strip.y, strip.x + strip.width, strip.y + strip.height,
                    0.5, .line))
        }
    }
}
