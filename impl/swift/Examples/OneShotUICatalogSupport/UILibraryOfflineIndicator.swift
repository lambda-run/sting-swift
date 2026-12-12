import StingRender
import OneShotUI

public struct UILibraryOfflineIndicatorState: Sendable {
    public var indicator = UIOfflineIndicator(online: false)
    public init() {}
}

public extension UILibrary {
    static func offlineIndicatorBody(width: Double, scroll: Double = 0) -> Rect {
        let r = card(114, width: width, scroll: scroll)
        return Rect(r.x + 20, r.y + 76, max(0, r.width - 40), 236)
    }
    /// The host prepares indicator at the mock window width before drawing.
    static func offlineIndicatorExample(
        in card: Rect, indicator: UIOfflineIndicator, focused: String? = nil,
        connectedPosition: Double? = nil, into list: inout DisplayList
    ) {
        let body = Rect(card.x + 20, card.y + 76, max(0, card.width - 40), 236)
        list.commands.append(
            .styledText(
                Rect(card.x + 20, card.y + 18, body.width, 23),
                [StyledTextRun("Offline indicator", .text, style: TextStyle(bold: true))], 14, false
            ))
        list.text(
            "Explains what still works and retries on its own", card.x + 20, card.y + 44,
            body.width, size: 11, ink: .muted)
        let window = Rect(body.x, body.y, body.width, 190)
        list.commands.append(.rounded(window, 8, .background))
        list.commands.append(.roundedStroke(window.inset(0.5), 8, 1, .line))
        list.commands.append(.clipRounded(window, 8))
        list.fill(Rect(window.x, window.y, window.width, 32), .panel)
        list.commands.append(
            .line(window.x, window.y + 32, window.x + window.width, window.y + 32, 1, .line))
        for i in 0..<3 {
            list.commands.append(
                .ellipse(Rect(window.x + 10 + Double(i) * 12, window.y + 12, 8, 8), .line))
        }
        list.commands.append(
            .rounded(Rect(window.x + 54, window.y + 9, max(0, window.width - 64), 14), 7, .raised))
        let x = window.x + 12, w = max(0, window.width - 24), y = window.y + 45
        list.commands.append(.rounded(Rect(x, y, 12, 12), 3, .accent))
        list.commands.append(.rounded(Rect(x + 20, y + 2, min(48, max(0, w - 20)), 8), 4, .line))
        for (i, f) in [0.70, 0.92, 0.84, 0.60].enumerated() {
            list.commands.append(
                .rounded(Rect(x, y + 24 + Double(i) * 16, w * f, i == 0 ? 12 : 8), 4, .line))
        }
        let tile = max(0, (w - 16) / 3)
        for i in 0..<3 {
            list.commands.append(
                .rounded(Rect(x + Double(i) * (tile + 8), window.y + 129, tile, 48), 4, .raised))
        }
        indicator.draw(
            id: "offline.indicator", in: window, focused: focused == "offline.indicator.retry",
            into: &list)
        list.commands.append(.unclip)
        let start = list.hits.count
        UIControls.toggle(
            "Connected", on: indicator.online, in: Rect(body.x, body.y + 202, body.width, 28),
            state: focused == "offline.indicator.connected" ? .focused : .normal,
            position: connectedPosition, value: "offline.indicator.connected", into: &list)
        if list.hits.count > start {
            list.hits[start].accessibility.role = .checkbox
            list.hits[start].accessibility.checked = indicator.online
            list.hits[start].accessibility.label = "Connected"
        }
    }
}
