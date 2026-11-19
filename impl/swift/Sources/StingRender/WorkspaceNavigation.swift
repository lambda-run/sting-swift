import OneShotUI
import Foundation

public enum WorkspaceNavigation {
    public struct Layout: Sendable {
        public let body, settings: Rect
        public let list: UIListLayout
        public init(in rect: Rect, scroll: Double = 0) {
            let footer = rect.height >= 112 ? 44.0 : 0
            body = Rect(rect.x, rect.y, rect.width, max(0, rect.height - footer))
            settings = Rect(
                rect.x + 4, rect.y + rect.height - footer + 6, max(0, rect.width - 8),
                footer > 0 ? 32 : 0)
            list = UIListLayout(
                in: Rect(body.x + 4, body.y + 8, max(0, body.width - 8), max(0, body.height - 16)),
                count: items.count, rowHeight: 38, scroll: scroll)
        }
    }
    public struct Item: Sendable {
        public let title: String
        public let value: QuickView
        public let icon: IconName
    }
    public static let items: [Item] = [
        Item(title: "All resources", value: .all, icon: .workspace),
        Item(title: "This Mac", value: .local, icon: .machine),
        Item(title: "Running", value: .running, icon: .process),
        Item(title: "Conversations", value: .chats, icon: .conversation),
        Item(title: "Artifacts", value: .files, icon: .artifact),
    ]
    public static func index(of view: QuickView) -> Int {
        items.firstIndex { $0.value == view } ?? 0
    }
    public static func moved(from view: QuickView, by delta: Int) -> QuickView {
        items[
            min(
                items.count - 1,
                max(0, index(of: view) + min(items.count, max(-items.count, delta))))
        ].value
    }
    public static func draw(
        selected: QuickView, in rect: Rect, position: Double? = nil, hovered: QuickView? = nil,
        scroll: Double = 0, into list: inout DisplayList
    ) {
        let first = list.hits.count
        list.commands.append(.clip(rect))
        defer {
            list.commands.append(.unclip)
            let hits = list.hits[first...].compactMap { hit -> HitRegion? in
                var hit = hit
                hit.rect = hit.rect.clipped(to: rect)
                return hit.rect.width > 0 && hit.rect.height > 0 ? hit : nil
            }
            list.hits.replaceSubrange(first..., with: hits)
        }
        let geometry = Layout(in: rect, scroll: scroll)
        list.commands.append(.clip(geometry.body))
        let y = position ?? Double(index(of: selected)) * 38
        UIControls.listRow(
            in: Rect(
                geometry.list.viewport.x, geometry.list.viewport.y + y - geometry.list.scroll,
                geometry.list.viewport.width, 32), selected: true, into: &list)
        for i in geometry.list.visibleRange {
            let item = items[i], frame = geometry.list.row(i)
            let row = Rect(frame.x, frame.y, frame.width, 32)
            if hovered == item.value, item.value != selected {
                UIControls.listRow(in: row, hovered: true, into: &list)
            }
            let ink: Ink = item.value == selected ? .text : .muted
            list.commands.append(.icon(Rect(row.x + 12, row.y + 8, 16, 16), item.icon, ink))
            list.text(item.title, row.x + 38, row.y + 7, max(0, row.width - 50), size: 12, ink: ink)
            let hit = row.clipped(to: geometry.body)
            if hit.width > 0, hit.height > 0 {
                list.hits.append(
                    HitRegion(
                        hit, .nav, item.value.rawValue, accessibilityLabel: item.title,
                        accessibilityRole: .radio, accessibilityChecked: item.value == selected))
            }
        }
        UIControls.scrollIndicator(
            in: geometry.body, contentHeight: Double(items.count) * 38 + 16,
            scroll: geometry.list.scroll, into: &list)
        list.commands.append(.unclip)
        if geometry.settings.height > 0 {
            let row = geometry.settings
            list.commands.append(.icon(Rect(row.x + 12, row.y + 8, 16, 16), .settings, .muted))
            list.text(
                "Settings", row.x + 38, row.y + 7, max(0, row.width - 50), size: 12, ink: .muted)
            list.hits.append(HitRegion(row, .settings, accessibilityLabel: "Settings"))
        }
    }
}
