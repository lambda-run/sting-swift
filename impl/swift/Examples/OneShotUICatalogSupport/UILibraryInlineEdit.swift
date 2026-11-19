import StingRender
import OneShotUI

public extension UILibrary {
    static func inlineEditBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(98, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 94, max(0, frame.width - 40), 72)
    }

    static func inlineEditExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Inline edit", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Click to edit, Enter saves, Esc cancels.", x, card.y + 44, width, size: 11, ink: .muted
        )
        state.inlineEdit.draw(
            id: "inline", in: Rect(x, card.y + 94, width, 72),
            focused: state.focusedValue == "inline.edit",
            hovered: state.hoveredValue == "inline.edit", at: p.hintTime,
            reducedMotion: p.reduceMotion,
            nativeEditor: true, into: &list)
        list.text(
            "Edits save when you leave the field.", x, card.y + 198, width, size: 11, ink: .muted)
    }
}
