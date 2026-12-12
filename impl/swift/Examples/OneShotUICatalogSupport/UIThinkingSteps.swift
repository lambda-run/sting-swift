import StingRender
import OneShotUI

public extension UILibrary {
    // The five showcase steps from OneShot UI's AI section.
    static let thinkingSteps: [UIThinkingStep] = [
        .init(
            "Understanding the request",
            detail: "Compare our pricing with two competitors and suggest a yearly discount.",
            duration: 1.2),
        .init(
            "Searching sources", detail: "Found pricing pages and two changelog posts.",
            sources: ["Pricing docs", "Changelog", "Community forum"], duration: 2.4),
        .init(
            "Comparing plans", detail: "Competitors discount yearly plans by 15 to 20%.",
            duration: 1.8),
        .init(
            "Checking the maths", detail: "24 × 12 × 0.8 = 230.40 a year, saving 57.60.",
            duration: 1.3),
        .init(
            "Drafting the answer", detail: "Recommend 20% off yearly, shown as €19 a month.",
            duration: 1.4),
    ]

    static func thinkingExample(
        state: UILibraryState, presentation: UILibraryPresentation,
        in rect: Rect, into list: inout DisplayList
    ) {
        list.text("Thinking steps", rect.x + 20, rect.y + 20, rect.width - 40, size: 15)
        list.text(
            "Select a completed step to read its details.", rect.x + 20, rect.y + 46,
            rect.width - 40, size: 12, ink: .muted)
        let body = Rect(rect.x + 20, rect.y + 80, rect.width - 40, max(0, rect.height - 140))
        state.thinking.draw(
            id: "thinking", in: body, at: presentation.hintTime,
            reducedMotion: presentation.reduceMotion, focused: state.focusedValue,
            openProgress: presentation.thinkingOpen, into: &list)
        UIControls.button(
            "Replay", in: Rect(rect.x + 20, rect.y + rect.height - 44, 96, 32),
            state: state.focusedValue == "thinking.replay" ? .focused : .normal,
            action: .choose, value: "thinking.replay", into: &list)
    }
}
