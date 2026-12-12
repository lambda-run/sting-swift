import CoreText
import Foundation
import OneShotUI
import StingProtocol

public enum WorkspaceBreadcrumbs {
    public struct Item: Equatable, Sendable {
        public let id: String
        public let title: String
    }

    public static func items(selectedID: String?, index: WorkspaceIndex) -> [Item] {
        guard let node = index.node(selectedID) else { return [] }
        return (index.ancestors(of: node.id) + [node]).map {
            Item(id: $0.id, title: $0.displayTitle)
        }
    }

    public static func draw(_ items: [Item], in rect: Rect, into list: inout DisplayList) {
        guard !items.isEmpty, rect.width >= 24 else { return }
        let font = TextTypography.font(size: 10)
        func width(_ title: String) -> Double {
            let text = NSAttributedString(
                string: title,
                attributes: [.init(kCTFontAttributeName as String): font])
            return min(
                180,
                ceil(
                    CTLineGetTypographicBounds(
                        CTLineCreateWithAttributedString(text), nil, nil, nil)) + 10)
        }
        var visible = items
        var hidden: Item?
        func totalWidth() -> Double {
            visible.reduce(0) { $0 + width($1.title) } + Double(max(0, visible.count - 1)) * 12
                + (hidden == nil ? 0 : 34)
        }
        while visible.count > 1 && totalWidth() > rect.width {
            hidden = visible.removeFirst()
        }
        if let hidden, rect.width >= 64 {
            visible.insert(Item(id: hidden.id, title: "…"), at: 0)
        }
        let fullPath = items.map(\.title).joined(separator: " / ")
        var x = rect.x
        for (offset, item) in visible.enumerated() {
            let w = min(width(item.title), max(0, rect.x + rect.width - x))
            guard w >= 16 else { break }
            let frame = Rect(x, rect.y, w, rect.height)
            list.text(
                item.title, x + 4, rect.y + 5, max(0, w - 8), size: 10,
                ink: offset == visible.count - 1 ? .text : .muted)
            list.hits.append(
                HitRegion(
                    frame, .breadcrumb, item.id,
                    accessibility: .init(label: "Go to \(item.title). \(fullPath)")))
            x += w
            if offset < visible.count - 1 {
                list.text("›", x + 3, rect.y + 5, 8, size: 10, ink: .muted)
                x += 12
            }
        }
    }
}
