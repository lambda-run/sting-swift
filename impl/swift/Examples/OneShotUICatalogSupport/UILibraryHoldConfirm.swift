import StingRender
import OneShotUI

public extension UILibrary {
    static func holdConfirmBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(95, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 96, min(220, max(0, frame.width - 40)), 60)
    }

    static func holdConfirmButton(width: Double, scroll: Double = 0) -> Rect {
        UIHoldToConfirm.layout(in: holdConfirmBody(width: width, scroll: scroll)).button
    }

    static func holdConfirmExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Hold to confirm", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Release early to cancel the action.", x, card.y + 44, width, size: 11, ink: .muted)
        let body = Rect(x, card.y + 96, min(220, width), 60)
        state.holdConfirm.draw(
            id: "hold.confirm", in: body, at: p.hintTime,
            label: "Hold to confirm", doneLabel: "Confirmed",
            status: .init(done: "Example confirmed"),
            focused: state.focusedValue == "hold.confirm",
            hovered: state.hoveredValue == "hold.confirm",
            reduceMotion: p.reduceMotion, into: &list)
        list.text(
            "Hold Space or Return · Esc cancels", x, card.y + 174, width, size: 10, ink: .muted)
        let result = "Demo confirmations: \(state.holdConfirmCount)"
        list.text(result, x, card.y + 197, width, size: 11, ink: .muted)
        list.hits.append(
            HitRegion(
                Rect(x, card.y + 194, width, 20), .feedbackStatus, "hold.confirm.result",
                accessibilityLabel: result, accessibilityRole: .staticText))
        UIControls.button(
            "Reset", in: Rect(x, card.y + 226, 88, 28),
            state: state.focusedValue == "hold.confirm.reset" ? .focused : .normal,
            action: .choose, value: "hold.confirm.reset", into: &list)
    }
}
