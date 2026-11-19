import StingRender
import OneShotUI

public extension UILibrary {
    static func sidebarWidth(_ width: Double) -> Double { width >= 1120 ? 240 : 0 }
    static func contentWidth(_ width: Double) -> Double { max(0, width - sidebarWidth(width)) }
    static func sidebarRect(width: Double, height: Double) -> Rect {
        Rect(12, contentTop - 8, max(0, sidebarWidth(width) - 24), max(0, height - contentTop - 12))
    }
    static func browseRect(width: Double) -> Rect { Rect(width - inset - 102, 62, 102, 32) }

    static let exampleNavigationGroups: [UIScrollNavigationGroup] = [
        .init(
            "workspace", "Workspace",
            items: [
                .init("overview", "Overview", target: 0),
                .init("activity", "Activity", target: 1),
            ]),
        .init(
            "settings", "Settings",
            items: [
                .init("appearance", "Appearance", target: 2),
                .init("shortcuts", "Shortcuts", target: 3),
            ]),
    ]

    static func sectionMenuExample(
        state: UILibraryState, in card: Rect, into list: inout DisplayList
    ) {
        let width = card.width - 40
        let menuWidth = min(208, width * 0.55)
        let menu = Rect(card.x + 20, card.y + 84, menuWidth, 154)
        let destination = Rect(menu.x + menu.width + 12, menu.y, width - menuWidth - 12, 154)
        UIScrollNavigation.draw(
            exampleNavigationGroups, id: "example.nav", in: menu,
            selected: state.exampleNavigationSelected, focused: state.focusedValue, into: &list)
        let items = exampleNavigationGroups.flatMap(\.items)
        if let item = items.first(where: { $0.id == state.exampleNavigationSelected }) {
            list.commands.append(.rounded(destination, 10, .background))
            list.commands.append(.roundedStroke(destination.inset(1), 9, 2, .accent))
            list.commands.append(.centerText(destination.inset(8), item.label, 13, .text, false))
            list.hits.append(
                HitRegion(
                    destination, .feedbackStatus, item.label,
                    accessibilityLabel: "Selected destination"))
        }
    }
    static func navigationScrollTarget(_ target: Int, width: Double, height: Double) -> Double {
        navigationScrollTarget(target, geometry: geometry(width: width), height: height)
    }
    static func navigationScrollTarget(
        _ target: Int, geometry: GalleryGeometry, height: Double
    ) -> Double {
        guard (0..<componentCount).contains(target) else { return 0 }
        return min(
            max(0, geometry.card(target).y - contentTop + 8),
            max(0, geometry.contentHeight - height))
    }
    static func navigationSelection(
        _ state: UILibraryState, width: Double, height: Double, scroll: Double
    ) -> UIScrollNavigationSelection? {
        navigationSelection(state, geometry: geometry(width: width), height: height, scroll: scroll)
    }
    static func navigationSelection(
        _ state: UILibraryState, geometry: GalleryGeometry, height: Double, scroll: Double
    ) -> UIScrollNavigationSelection? {
        let anchors = componentOrder.map {
            UIScrollNavigationAnchor(target: $0, top: geometry.card($0).y)
        }
        let atEnd = scroll >= max(0, geometry.contentHeight - height) - 0.5
        var active = UIScrollNavigation.activeSelection(
            navigationGroups, anchors: anchors, scroll: scroll, topInset: contentTop - 8,
            atEnd: atEnd)
        // A row's trailing padding must not keep it selected after the next row
        // becomes the readable content. Compare the first two visible rows;
        // large diagrams retain selection while they occupy more of the view.
        let viewportTop = scroll + contentTop - 8, viewportBottom = scroll + height
        if !atEnd, let current = active {
            let top = geometry.card(current.target).y
            if top < viewportTop, let next = anchors.first(where: { $0.top > top + 0.5 }) {
                func visibleHeight(_ rowTop: Double) -> Double {
                    let bottom =
                        anchors.filter { abs($0.top - rowTop) < 0.5 }.map {
                            geometry.card($0.target).y
                                + geometry.card($0.target).height
                        }.max() ?? rowTop
                    return max(0, min(bottom, viewportBottom) - max(rowTop, viewportTop))
                }
                if visibleHeight(next.top) > visibleHeight(top) + 0.5 {
                    active = UIScrollNavigation.selection(
                        for: next.target, in: navigationGroups)
                }
            }
        }
        guard let active, let selected = state.navigationSelected, selected.hasPrefix("c"),
            let target = Int(selected.dropFirst()),
            (0..<componentCount).contains(target),
            let requested = UIScrollNavigation.selection(for: target, in: navigationGroups)
        else { return active }
        // A click can choose the right card of a shared row, or a final card whose
        // jump is clamped by the document end. It cannot select distant content
        // before the animated viewport actually gets there.
        let sameRow =
            abs(geometry.card(target).y - geometry.card(active.target).y) < 0.5
        let reached =
            abs(scroll - navigationScrollTarget(target, geometry: geometry, height: height)) < 0.5
        return sameRow || reached ? requested : active
    }
    static func graphBody(_ index: Int, width: Double, scroll: Double = 0) -> Rect {
        let box = card(index, width: width, scroll: scroll)
        return Rect(box.x + 20, box.y + 76, box.width - 40, 242)
    }
    static func stateDiagramBody(width: Double, scroll: Double = 0) -> Rect {
        let box = card(71, width: width, scroll: scroll)
        return Rect(box.x + 20, box.y + 76, box.width - 40, 204)
    }
}
