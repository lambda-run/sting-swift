import StingRender
import OneShotUI

public struct UILibraryMonthYearState: Sendable {
    public static let ids = [
        "month.year.month", "month.year.year", "month.year.disabled", "month.year.empty",
    ]
    public static let labels = ["Billing month", "Graduation year", "Disabled", "Empty"]
    public var pickers: [UIMonthYearPicker]
    public init() {
        let today = UIYearMonth(year: 2026, month: 11)!
        pickers = [
            UIMonthYearPicker(
                month: UIYearMonth(year: 2026, month: 11),
                maximum: UIYearMonth(year: 2027, month: 12), today: today),
            UIMonthYearPicker(year: 2024, maximum: UIYearMonth(year: 2030, month: 1), today: today),
            UIMonthYearPicker(month: UIYearMonth(year: 2026, month: 1), today: today),
            UIMonthYearPicker(year: nil, today: today),
        ]
        pickers[2].disabled = true
    }
    public static func index(for trigger: String) -> Int? { ids.firstIndex(of: trigger) }
}

public extension UILibrary {
    static func monthYearContentHeight(width: Double) -> Double { width >= 312 ? 160 : 312 }
    static func monthYearExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40), columns = width >= 312 ? 2 : 1,
            fieldWidth = max(0, (width - Double(columns - 1) * 12) / Double(columns))
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Month and year", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "The calendar’s quick picker on its own.", x, card.y + 44, width, size: 11, ink: .muted)
        for index in state.monthYear.pickers.indices {
            let left = x + Double(index % columns) * (fieldWidth + 12),
                top = card.y + 80 + Double(index / columns) * 76
            list.text(
                UILibraryMonthYearState.labels[index], left, top, fieldWidth, size: 12,
                ink: index == 2 ? .muted : .text)
            let id = UILibraryMonthYearState.ids[index]
            state.monthYear.pickers[index].drawTrigger(
                id: id, in: Rect(left, top + 24, fieldWidth, 36),
                label: UILibraryMonthYearState.labels[index],
                focused: state.focusedValue == id, hovered: state.hoveredValue == id, into: &list)
        }
    }
}
