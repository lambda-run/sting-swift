import StingRender
import OneShotUI

public extension UILibrary {
    static let inferenceKeys = ["regression", "forest", "polar"]
    static func chartReveal(since began: Double?, at time: Double, reduced: Bool) -> Double {
        guard !reduced else { return 1 }
        var intro = ControlSpring(0, style: .init(response: 0.8, damping: 0.85))
        intro.retarget(1, at: 0)
        intro.advance(to: max(0, time - (began ?? time)))
        return min(1, max(0, intro.value))
    }
    static func inferenceBody(_ index: Int, width: Double, scroll: Double = 0) -> Rect {
        let card = card(index, width: width, scroll: scroll)
        return Rect(card.x + 20, card.y + 76, card.width - 40, 242)
    }
    static func inferenceCard(
        _ index: Int, in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let key = inferenceKeys[index - 81], id = "stat." + key,
            rect = Rect(card.x + 20, card.y + 76, card.width - 40, 242)
        let hover = state.hoveredValue.flatMap {
            $0.hasPrefix(id + ".") ? Int($0.split(separator: ".").last ?? "") : nil
        }
        let
            selected =
                key == "polar"
                ? state.polarHover ?? hover ?? state.statistics.selected[id]
                : hover ?? state.statistics.selected[id], focused = state.focusedValue == id
        let title =
            index == 81
            ? "Regression with confidence band" : (index == 82 ? "Forest plot" : "Polar area")
        let subtitle =
            index == 81
            ? "A fitted line, confidence and prediction intervals."
            : (index == 82
                ? "Effect sizes, uncertainty and a pooled estimate."
                : "Equal angles, with radius scaled by value.")
        list.commands.append(
            .styledText(
                Rect(card.x + 20, card.y + 18, card.width - 40, 22.4),
                [StyledTextRun(title, .text, style: TextStyle(bold: true))], 14, false))
        list.text(subtitle, card.x + 20, card.y + 44, card.width - 40, size: 11, ink: .muted)
        if index == 81 {
            UIRegressionChart.draw(
                state.statistics.regressionFrame(
                    at: p.hintTime, seen: state.compactSeen[key], reduced: p.reduceMotion), id: id,
                in: rect, prediction: state.statistics.prediction, selectedIndex: selected,
                focused: focused, into: &list)
            let start = list.hits.count
            UIControls.toggle(
                "Prediction interval", on: state.statistics.prediction,
                in: Rect(card.x + 144, card.y + 344, card.width - 164, 32),
                state: state.focusedValue == id + ".prediction" ? .focused : .normal,
                position: p.predictionPosition, action: .choose, value: id + ".prediction",
                into: &list)
            if list.hits.count > start {
                list.hits[start].accessibility.role = .checkbox
                list.hits[start].accessibility.checked = state.statistics.prediction
            }
        } else if index == 82 {
            UIForestPlot.draw(
                state.statistics.forestFrame(
                    at: p.hintTime, seen: state.compactSeen[key], reduced: p.reduceMotion), id: id,
                in: rect, selectedIndex: selected, focused: focused, into: &list)
        } else {
            UIPolarAreaChart.draw(
                UIPolarAreaChart.example, id: id, in: rect, selectedIndex: selected,
                focused: focused, reveal: p.compactReveal[key] ?? 1, into: &list)
        }
        let action = index == 83 ? "Replay motion" : "Resample",
            value = id + (index == 83 ? ".replay" : ".resample")
        UIControls.button(
            action, in: Rect(card.x + 20, card.y + 344, index == 81 ? 112 : 140, 32),
            state: state.focusedValue == value ? .focused : .normal, action: .choose, value: value,
            into: &list)
        let note =
            index == 81
            ? "← / → inspect fitted values · Esc clears"
            : (index == 82
                ? "← / → inspect rows and the pooled estimate"
                : "← / → inspect slices · Esc clears")
        list.text(note, card.x + 20, card.y + 382, card.width - 40, size: 10, ink: .muted)
    }
}
