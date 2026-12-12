import StingRender
import OneShotUI

public extension UILibrary {
    static func imageCompareBody(width: Double, scroll: Double = 0) -> Rect {
        let card = card(99, width: width, scroll: scroll)
        return Rect(card.x + 20, card.y + 76, max(0, card.width - 40), 242)
    }

    static func imageCompareExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Before / after", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Drag the handle or use arrow keys.", x, card.y + 44, width, size: 11, ink: .muted)
        state.imageCompare.draw(
            id: "media.compare", in: Rect(x, card.y + 76, width, 242),
            sliderAction: .adjustSlider, focused: state.focusedValue == "slider:media.compare",
            into: &list)
        list.text("← / → adjust · Home / End", x, card.y + 344, width, size: 10, ink: .muted)
    }
}
