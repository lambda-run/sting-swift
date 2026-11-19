import StingRender
import OneShotUI

public extension UILibrary {
    static let distributionKeys = ["stacked", "histogram", "candles"]
    static func distributionCard(
        _ index: Int, in rect: Rect, state: UILibraryState, presentation: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let key = distributionKeys[index - 75], id = "more." + key,
            body = Rect(rect.x + 20, rect.y + 76, rect.width - 40, 242)
        let hover = state.hoveredValue.flatMap {
            $0.hasPrefix(id + ".") ? Int($0.split(separator: ".").last ?? "") : nil
        }
        let selected = hover ?? state.moreSelected[id], focused = state.focusedValue == id,
            reveal = presentation.compactReveal[key] ?? 1
        let title = index == 75 ? "Stacked area" : (index == 76 ? "Histogram" : "Candlestick")
        let description =
            index == 75
            ? "Composition over time, with shared baselines."
            : (index == 76
                ? "Inspect the count in each latency interval."
                : "Daily open, high, low and close.")
        list.commands.append(
            .styledText(
                Rect(rect.x + 20, rect.y + 18, rect.width - 40, 22.4),
                [StyledTextRun(title, .text, style: TextStyle(bold: true))], 14, false))
        list.text(description, rect.x + 20, rect.y + 44, rect.width - 40, size: 11, ink: .muted)
        if chartBodyVisible(body, height: list.height) {
            switch index {
            case 75:
                UIStackedAreaChart.draw(
                    UIStackedAreaChart.exampleRows, series: UIStackedAreaChart.exampleSeries,
                    id: id, in: body, selected: selected, focused: focused, reveal: reveal,
                    into: &list)
            case 76:
                UIHistogramChart.draw(
                    UIHistogramChart.example(), id: id, in: body, selectedIndex: selected,
                    focused: focused, reveal: reveal, into: &list)
            default:
                UICandlestickChart.draw(
                    UICandlestickChart.example, id: id, in: body, selectedIndex: selected,
                    focused: focused, reveal: reveal, into: &list)
            }
        }
        UIControls.button(
            "Replay motion", in: Rect(rect.x + 20, rect.y + 344, 140, 32),
            state: state.focusedValue == "more.replay." + key ? .focused : .normal, action: .choose,
            value: "more.replay." + key, into: &list)
        list.text(
            "← / → inspect · Home / End · Esc clears", rect.x + 20, rect.y + 382, rect.width - 40,
            size: 10, ink: .muted)
    }
}
