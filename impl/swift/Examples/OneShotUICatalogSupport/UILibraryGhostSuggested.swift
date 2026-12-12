import StingRender
import OneShotUI

public extension UILibrary {
    static func ghostTextFixture() -> UIGhostTextInput {
        UIGhostTextInput(
            value: "Thanks", placeholder: "Write a message",
            suggestions: [
                "Thanks for the quick turnaround!", "Thanks, I’ll take a look today.",
                "Let’s sync tomorrow at 10.", "Looks great, ship it.",
            ])
    }
    static let suggestedEditBefore =
        "I just wanted to quickly reach out to let you know that the meeting will probably have to be moved a little bit later."
    static let suggestedEditAfter = "The meeting is moving to 3 pm."
    static func suggestedEditFixture() -> UISuggestedEdit {
        UISuggestedEdit(
            before: suggestedEditBefore, supportsRequest: true, action: "Make it concise")
    }
    static func ghostTextBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(110, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 80, max(0, frame.width - 40), 66)
    }
    static func suggestedEditBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(111, width: width, scroll: scroll)
        return Rect(
            frame.x + 20, frame.y + 80, max(0, frame.width - 40), max(0, frame.height - 100))
    }
    /// Cache this once for an authored width in the gallery's height table.
    /// Prepares the resolved fixture so all idle/review/applied states fit.
    static func suggestedEditHeight(width: Double) -> Double {
        var edit = UISuggestedEdit(
            before: suggestedEditBefore, after: suggestedEditAfter, supportsRequest: true,
            action: "Make it concise")
        edit.prepare(width: width)
        return edit.maximumHeight(width: width) + 100
    }
    static func ghostTextExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        horizontalScroll: Double = 0, nativeEditor: Bool = true, into list: inout DisplayList
    ) {
        let width = max(0, card.width - 40), x = card.x + 20
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Ghost text", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Type “Thanks”, press Tab or click the suggestion.", x, card.y + 44, width, size: 11,
            ink: .muted)
        state.ghostText.draw(
            in: Rect(x, card.y + 80, width, 66), nativeEditor: nativeEditor,
            horizontalScroll: horizontalScroll, focused: state.focusedValue == "ghost.text.input",
            hovered: state.hoveredValue == "ghost.text.accept", reducedMotion: p.reduceMotion,
            into: &list)
    }
    static func suggestedEditExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let width = max(0, card.width - 40), x = card.x + 20
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Suggested edit", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Review a rewrite, accept or reject it, then undo.", x, card.y + 44, width, size: 11,
            ink: .muted)
        state.suggestedEdit.draw(
            in: Rect(x, card.y + 80, width, max(0, card.height - 100)), focused: state.focusedValue,
            hovered: state.hoveredValue, into: &list)
    }
}
