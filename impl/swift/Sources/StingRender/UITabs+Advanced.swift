import Foundation
import OneShotUI

public extension TabPlacement {
    var sourceTabOrientation: UITabNavigation.Orientation {
        self == .vertical ? .vertical : .horizontal
    }
}
public enum UIAdvancedTabIcon: Sendable {
    case profile, billing
    case icon(IconName)
}
public extension UITabs {
    /// Reuses the actual production UITab records, UITabStripLayout.row/viewport
    /// and UITabs.draw. This adapter adds source roving metadata/disabled state,
    /// right-edge settings indicator, accessories and scroll edge fades only.
    static func drawAdvanced(
        _ tabs: [UITab], navigation: UITabNavigation, layout: UITabStripLayout, id: String,
        label: String, parentID: String? = nil, icons: [String: UIAdvancedTabIcon] = [:],
        hoveredID: String? = nil, focusedID: String? = nil, into list: inout DisplayList
    ) {
        guard layout.frame.width > 0, layout.frame.height > 0 else { return }
        var group = HitRegion(
            layout.frame, .choose, id + ".list", accessibilityLabel: label,
            accessibilityRole: .group)
        group.accessibilityOnly = true
        group.accessibilityParentID = parentID
        group.accessibilityHelp =
            (layout.vertical ? "Vertical" : "Horizontal") + " tab list. "
            + (layout.vertical ? "Up and Down" : "Left and Right")
            + " move; Home and End jump; Enter or Space activate."
        list.hits.append(group)
        var strip = DisplayList(width: list.width, height: list.height)
        let position = navigation.indicatorRect.map { layout.vertical ? $0.y : $0.x }
        draw(
            tabs, selectedID: navigation.selectedID, layout: layout, selectionPosition: position,
            hoveredID: hoveredID, focusedID: focusedID, selectAction: .choose,
            overflowAction: .choose, into: &strip)
        var verticalIndicator: DrawCommand?
        for command in strip.commands {
            if case .rounded(let r, let radius, let ink) = command {
                if layout.vertical, ink.role == .text, abs(ink.a - 0.07) < 0.0001 { continue }  // Source settings has no selected tile fill.
                if layout.vertical, r.width == 2, ink.role == .text, ink.a == 1 {
                    verticalIndicator = .rounded(
                        Rect(
                            layout.viewport.x + layout.viewport.width - 1, r.y - 5, 2,
                            max(0, r.height + 10)), radius, ink)
                    continue
                }
            }
            if case .text(let r, let text, let size, let ink, let mono) = command,
                let index = layout.visibleRange.first(where: {
                    layout.row($0).contains(r.x + r.width / 2, r.y + r.height / 2)
                }), tabs.indices.contains(index)
            {
                let tab = tabs[index], disabled = navigation.disabled.contains(tab.id),
                    accessory = icons[tab.id], shift = accessory == nil ? 0.0 : 22.0,
                    unreserved = tab.closable ? 0.0 : 8.0
                list.commands.append(
                    .text(
                        Rect(r.x + shift, r.y, max(0, r.width - shift + unreserved), r.height),
                        text, size, disabled ? .muted.opacity(0.5) : ink, mono))
                continue
            }
            list.commands.append(command)
        }
        if let verticalIndicator { list.commands.append(verticalIndicator) }
        // Accessibility follows source order even when only a middle subset
        // of triggers is painted and participates in pointer hit testing.
        for (index, tab) in tabs.enumerated() {
            if var hit = strip.hits.first(where: {
                $0.accessibilityRole == .tab && $0.value == tab.value
            }) {
                if !tab.closable { hit.rect = layout.row(index).clipped(to: layout.viewport) }
                hit.value = id + ".tab." + tab.id
                hit.keyboardID = hit.value
                hit.accessibilityParentID = id + ".list"
                hit.accessibilityEnabled = !navigation.disabled.contains(tab.id)
                hit.accessibilityHelp =
                    (tab.id == navigation.tabStopID ? "Tab stop. " : "")
                    + (navigation.activation == .manual
                        ? "Manual activation: arrows move focus; Enter or Space selects."
                        : "Arrows move focus and selection.")
                list.hits.append(hit)
            } else {
                var hit = HitRegion(
                    Rect(layout.viewport.x, layout.viewport.y, 0, 0), .choose,
                    id + ".tab." + tab.id,
                    accessibilityLabel: "Open " + tab.title + ", tab \(index+1) of \(tabs.count)"
                        + (tab.id == navigation.selectedID ? ", selected" : ""),
                    accessibilityRole: .tab, accessibilityChecked: tab.id == navigation.selectedID)
                hit.keyboardID = hit.value
                hit.accessibilityParentID = id + ".list"
                hit.accessibilityOnly = true
                hit.accessibilityEnabled = !navigation.disabled.contains(tab.id)
                hit.accessibilityHelp =
                    "Outside the visible scroll region. Activating reveals this tab."
                list.hits.append(hit)
            }
        }
        list.commands.append(.clip(layout.viewport))
        for i in layout.visibleRange where tabs.indices.contains(i) {
            let tab = tabs[i]
            guard let icon = icons[tab.id] else { continue }
            let row = layout.row(i), rect = Rect(row.x + 10, row.y + (row.height - 14) / 2, 14, 14),
                ink: Ink = navigation.disabled.contains(tab.id) ? .muted.opacity(0.5) : .muted
            switch icon {
            case .icon(let name): list.commands.append(.icon(rect, name, ink))
            case .billing:
                list.commands.append(.roundedStroke(Rect(rect.x, rect.y + 2, 14, 10), 2, 1.2, ink))
                list.commands.append(
                    .line(rect.x + 1, rect.y + 5, rect.x + 13, rect.y + 5, 1.2, ink))
            case .profile:
                list.commands.append(
                    .arc(Rect(rect.x + 4, rect.y, 6, 6), 0, 2 * Double.pi, 1.2, ink))
                list.commands.append(
                    .arc(Rect(rect.x + 1, rect.y + 7, 12, 11), Double.pi, 2 * Double.pi, 1.2, ink))
            }
        }
        list.commands.append(.unclip)
        if !layout.vertical {
            list.commands.append(
                .line(
                    layout.viewport.x, layout.viewport.y + layout.viewport.height - 0.5,
                    layout.viewport.x + layout.viewport.width,
                    layout.viewport.y + layout.viewport.height - 0.5, 1, .line))
            let fadeWidth = min(20, layout.viewport.width / 2)
            for step in 0..<16 {
                let f = Double(step) / 16, alpha = (1 - f) * 0.97, w = fadeWidth / 16 + 0.2
                if navigation.leadingFade > 0 {
                    list.commands.append(
                        .fill(
                            Rect(
                                layout.viewport.x + fadeWidth * f, layout.viewport.y, w,
                                layout.viewport.height),
                            .panel.opacity(alpha * navigation.leadingFade)))
                }
                if navigation.trailingFade > 0 {
                    list.commands.append(
                        .fill(
                            Rect(
                                layout.viewport.x + layout.viewport.width - fadeWidth * f - w,
                                layout.viewport.y, w, layout.viewport.height),
                            .panel.opacity(alpha * navigation.trailingFade)))
                }
            }
        } else {
            list.commands.append(
                .line(
                    layout.viewport.x + layout.viewport.width, layout.viewport.y,
                    layout.viewport.x + layout.viewport.width,
                    layout.viewport.y + layout.viewport.height, 1, .line))
        }
    }
}
