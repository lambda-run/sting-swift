import StingRender
import OneShotUI

public extension UILibrary {
    static let confidenceFields: [UIConfidenceField] = [
        .init("Name", value: "Alex Lee", confidence: 0.98),
        .init("Company", value: "Northwind", confidence: 0.95),
        .init(
            "Phone", value: "+41 44 123 45 67", confidence: 0.48,
            options: ["+41 44 123 45 67", "+41 44 123 45 61"]),
        .init(
            "Date", value: "7 Nov 2026", confidence: 0.54, prompt: "7 or 1 Nov?",
            options: ["7 Nov 2026", "1 Nov 2026"]),
    ]

    static func confidenceRow(_ index: Int, width: Double, scroll: Double = 0) -> Rect {
        let frame = card(94, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 76 + Double(index) * 40, max(0, frame.width - 40), 40)
    }

    static func confidenceExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Confidence flags", .text, style: TextStyle(bold: true))], 14, false)
        )
        list.text(
            "Review uncertain values and confirm the correction.", x, card.y + 44, width, size: 11,
            ink: .muted)
        for (index, field) in state.confidenceFields.enumerated() {
            let id = "confidence.field.\(index)"
            field.draw(
                id: id, in: Rect(x, card.y + 76 + Double(index) * 40, width, 40),
                focused: state.focusedValue == id,
                expanded: state.confidenceMenu == index,
                resolutionProgress: p.confidenceProgress.indices.contains(index)
                    ? p.confidenceProgress[index] : 1, into: &list)
        }
        UIControls.button(
            "Reset", in: Rect(x, card.y + 258, 88, 30),
            state: state.focusedValue == "confidence.reset" ? .focused : .normal,
            action: .choose, value: "confidence.reset", into: &list)
    }
}
