import StingRender
import OneShotUI

public extension UILibrary {
    static let signaturePadCardHeight = 334.0
    static func signaturePadBody(width: Double, scroll: Double = 0) -> Rect {
        let card = card(108, width: width, scroll: scroll), bodyWidth = max(0, card.width - 40)
        return Rect(card.x + 20, card.y + 76, bodyWidth, UISignaturePad().height(width: bodyWidth))
    }
    static func signaturePadExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Signature pad", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Smooth, pressure-like strokes. Undo stroke by stroke.", x, card.y + 44, width,
            size: 11, ink: .muted)
        state.signaturePad.draw(
            id: "signature.pad",
            in: Rect(x, card.y + 76, width, state.signaturePad.height(width: width)),
            at: p.hintTime, focused: state.focusedValue, hovered: state.hoveredValue,
            reducedMotion: p.reduceMotion, into: &list)
        // Source toast text is provided by the model announcement after export.
        if !state.signaturePad.announcement.isEmpty {
            list.text(
                state.signaturePad.announcement, x, card.y + card.height - 26, width, size: 10,
                ink: state.signaturePad.confirmed ? .success : .muted)
        }
    }
}
