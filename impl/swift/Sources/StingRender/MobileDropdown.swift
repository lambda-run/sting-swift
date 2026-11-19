import OneShotUI

public typealias MobileMenuItem = OneShotUI.UIMenuItem

/// Uses the same OneShotUI menu drawing and placement as desktop menus, with
/// 44-point touch rows. The host handles presentation and invokes the selected ID.
public enum MobileDropdownLayout {
    public static func scrollLimit(items: [MobileMenuItem], viewport: Rect) -> Double {
        max(
            0,
            items.reduce(8.0) { $0 + ($1.navigable ? max(44, $1.height) : $1.height) }
                - max(0, viewport.height - 16))
    }
    public static func draw(
        items: [MobileMenuItem], anchor: Rect, viewport: Rect,
        theme: ColorTheme, scrollOffset: Double = 0
    ) -> DisplayList {
        var list = DisplayList(
            width: viewport.x + viewport.width, height: viewport.y + viewport.height)
        let layout = UIMenuPanelLayout(
            items: items, selected: -1,
            at: Rect(anchor.x + anchor.width, anchor.y + anchor.height + 6, 0, 0),
            viewport: viewport, width: min(280, viewport.width - 16), rightToLeft: true,
            minimumRowHeight: 44, scrollOffset: scrollOffset)
        UIContextMenu.draw(items, selected: -1, layout: layout, id: "mobile-menu", into: &list)
        // Carry stable action identities across menu levels, independent of row labels.
        list.hits = list.hits.compactMap { hit in
            guard let index = Int(hit.value.split(separator: ".").last ?? ""),
                items.indices.contains(index)
            else { return nil }
            var hit = hit
            hit.value = items[index].id
            return hit
        }
        list.commands = list.commands.map { $0.resolvingColors(with: theme) }
        return list
    }
}
