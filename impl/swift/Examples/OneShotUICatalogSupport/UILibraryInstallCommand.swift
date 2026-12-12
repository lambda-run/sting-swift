import StingRender
import OneShotUI

public extension UILibrary {
    static let installPackage = "motion number-flow"

    static func installCommandBody(width: Double, scroll: Double = 0) -> Rect {
        let card = card(96, width: width, scroll: scroll)
        return Rect(card.x + 20, card.y + 82, max(0, card.width - 40), 112)
    }

    static func installCommandExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        managerPosition: Double? = nil, into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Install command", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Choose a package manager and copy its command.", x, card.y + 44, width, size: 11,
            ink: .muted)
        state.installCommand.draw(
            id: "install.command", in: Rect(x, card.y + 82, width, 112), at: p.hintTime,
            focused: state.focusedValue, compact: list.width < 640,
            managerPosition: managerPosition, reducedMotion: p.reduceMotion, into: &list)
        list.text("← / → select · Home / End", x, card.y + 216, width, size: 10, ink: .muted)
    }
}
