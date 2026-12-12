import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static func tagsOverTimeFixture() -> UITagsOverTime { UITagsOverTime() }
    /// Parent card plan must reserve this state-dependent full-width extent.
    static func tagsOverTimeCardHeight(width: Double, state: UILibraryState, at time: Double)
        -> Double
    {
        104 + state.tagsOverTime.height(at: time)
    }
    static func tagsOverTimeBody(
        width: Double, scroll: Double = 0, state: UILibraryState, at time: Double
    ) -> Rect {
        let frame = card(109, width: width, scroll: scroll)
        return Rect(
            frame.x + 20, frame.y + 84, max(0, frame.width - 40),
            state.tagsOverTime.height(at: time))
    }
    static func tagsOverTimeExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        coarse: Bool = false, into list: inout DisplayList
    ) {
        let width = max(0, card.width - 40),
            body = Rect(card.x + 20, card.y + 84, width, max(0, card.height - 104))
        list.commands.append(
            .styledText(
                Rect(card.x + 20, card.y + 18, width, 23),
                [StyledTextRun("Tags over time", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "One workday, six annotation styles, lanes, a state ribbon and a linked journal.",
            card.x + 20, card.y + 44, width, size: 11, ink: .muted)
        state.tagsOverTime.draw(
            id: "charts.tags", in: body, focused: state.focusedValue, coarse: coarse, into: &list)
    }
}
