import StingRender
import OneShotUI

public extension UILibrary {
    static func agentPlanBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(97, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 76, max(0, frame.width - 40), 160)
    }

    static func agentPlanExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Agent plan", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Follow a plan as its steps complete.", x, card.y + 44, width, size: 11, ink: .muted)
        state.agentPlan.plan.draw(
            id: "agent.plan", in: Rect(x, card.y + 76, width, 160), at: p.hintTime,
            displayedProgress: p.agentPlanProgress, reducedMotion: p.reduceMotion, into: &list)
        let status = state.agentPlan.statusText
        list.text(status, x, card.y + 246, width, size: 11, ink: .muted)
        list.hits.append(
            HitRegion(
                Rect(x, card.y + 243, width, 22), .feedbackStatus, "agent.plan.status",
                accessibilityLabel: status, accessibilityRole: .staticText))
        UIControls.button(
            "Replay", in: Rect(x, card.y + 280, 88, 28),
            state: state.focusedValue == "agent.plan.replay" ? .focused : .normal,
            action: .choose, value: "agent.plan.replay", into: &list)
    }
}
