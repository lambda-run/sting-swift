import StingRender
import OneShotUI

public extension UILibrary {
    static let sankey = try! UISankeyChart(
        sources: [
            .init("organic", "Organic", color: .hex(0x7B78D8)),
            .init("paid", "Paid", color: .accent),
        ],
        targets: [
            .init("signup", "Signed up", color: .success),
            .init("bounced", "Bounced", color: .muted),
            .init("browsing", "Browsing", color: .warning),
        ],
        links: [
            .init("organic-signup", source: "organic", target: "signup", value: 30),
            .init("organic-bounced", source: "organic", target: "bounced", value: 18),
            .init("organic-browsing", source: "organic", target: "browsing", value: 12),
            .init("paid-signup", source: "paid", target: "signup", value: 15),
            .init("paid-bounced", source: "paid", target: "bounced", value: 17),
            .init("paid-browsing", source: "paid", target: "browsing", value: 8),
        ]
    )

    static func sankeyBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(93, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 76, max(0, frame.width - 40), 300)
    }

    static func sankeyCard(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = card.width - 40, body = Rect(x, card.y + 76, width, 300)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Sankey", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Follow the flows between sources and destinations.", x, card.y + 44, width, size: 11,
            ink: .muted)
        if chartBodyVisible(body, height: list.height) {
            sankey.draw(
                id: "graphs.sankey", in: body,
                selection: state.sankeyHover ?? state.sankeySelection,
                focused: state.focusedValue == "graphs.sankey",
                reveal: p.compactReveal["sankey"] ?? 1,
                linkOpacities: p.sankeyLinkOpacities.isEmpty ? nil : p.sankeyLinkOpacities,
                into: &list)
        }
        let selection = state.sankeyHover ?? state.sankeySelection
        if selection != nil {
            list.text(sankey.summary(selection), x, card.y + 388, width, size: 11)
        } else {
            list.text(
                "Hover or click a flow · Arrow keys inspect · Esc clears", x, card.y + 388, width,
                size: 10, ink: .muted)
        }
        UIControls.button(
            "Replay motion", in: Rect(x, card.y + 414, 132, 28),
            state: state.focusedValue == "graphs.sankey.replay" ? .focused : .normal,
            action: .choose, value: "graphs.sankey.replay", into: &list)
    }
}
