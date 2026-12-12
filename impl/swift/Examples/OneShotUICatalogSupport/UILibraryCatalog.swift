import StingRender
import OneShotUI

public extension UILibrary {
    static let catalogKeys = ["treemap", "forecast", "combo", "sparks"]
    static func catalogBody(_ index: Int, width: Double, scroll: Double = 0) -> Rect {
        let card = card(index, width: width, scroll: scroll)
        return Rect(
            card.x + 20, card.y + 76, card.width - 40, index == 84 ? 204 : (index == 87 ? 380 : 242)
        )
    }
    static func sparkTile(_ index: Int, in body: Rect) -> Rect {
        let width = max(0, (body.width - 10) / 2)
        return Rect(
            body.x + Double(index % 2) * (width + 10), body.y + 210 + Double(index / 2) * 82, width,
            76)
    }
    static func sparksSummary(_ state: UILibraryCatalogState, selected: Int?) -> String {
        if let selected, selected < 5 {
            return UITickerTable.summary(state.tickers, selectedIndex: selected)
        }
        let modes: [UISparkChart.Variant] = [.line, .bars, .winloss, .area]
        if let selected, (5..<9).contains(selected) {
            return UISparkChart.summary(
                state.variants, variant: modes[selected - 5], target: selected == 8 ? 55 : nil)
        }
        return "Live sparklines. " + UITickerTable.summary(state.tickers)
            + " Line with minimum and maximum, bars, win/loss, and area with target 55."
    }
    static func catalogCard(
        _ index: Int, in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let key = catalogKeys[index - 84], id = "catalog." + key, model = state.catalog,
            body = Rect(
                card.x + 20, card.y + 76, card.width - 40,
                index == 84 ? 204 : (index == 87 ? 380 : 242))
        let
            hover = state.hoveredValue.flatMap {
                $0.hasPrefix(id + ".") ? Int($0.split(separator: ".").last ?? "") : nil
            }, selected = hover ?? model.selected[id], focused = state.focusedValue == id,
            reveal = p.compactReveal[key] ?? 1
        let title =
            index == 84
            ? "Treemap"
            : (index == 85
                ? "Line with forecast band" : (index == 86 ? "Combo bar + line" : "Sparklines"))
        let subtitle =
            index == 84
            ? "Area follows value; tiles reflow when data changes."
            : (index == 85
                ? "Actual, forecast and a widening 80% range."
                : (index == 86
                    ? "Orders and conversion, each with its own axis."
                    : "Five live tickers and four word-sized chart styles."))
        list.commands.append(
            .styledText(
                Rect(card.x + 20, card.y + 18, card.width - 40, 22.4),
                [StyledTextRun(title, .text, style: TextStyle(bold: true))], 14, false))
        list.text(subtitle, card.x + 20, card.y + 44, card.width - 40, size: 11, ink: .muted)
        if index == 84 {
            UITreemap.draw(
                model.treeFrame(
                    at: p.hintTime, seen: state.compactSeen[key], reduced: p.reduceMotion), id: id,
                in: body, selectedIndex: selected, focused: focused, show: .percent, reveal: reveal,
                reducedMotion: p.reduceMotion, into: &list)
            UIControls.toggle(
                "Auto-play", on: model.treemapAuto,
                in: Rect(card.x + 20, card.y + 296, card.width - 40, 32),
                state: state.focusedValue == id + ".auto" ? .focused : .normal,
                position: p.treemapAutoPosition, action: .choose, value: id + ".auto", into: &list)
            list.hits[list.hits.count - 1].accessibility.role = .checkbox
            list.hits[list.hits.count - 1].accessibility.checked = model.treemapAuto
            let width = (card.width - 56) / 3
            for (i, label) in ["Randomise", "Grow one", "Shuffle"].enumerated() {
                let value = id + "." + ["randomise", "grow", "shuffle"][i]
                UIControls.button(
                    label, in: Rect(card.x + 20 + Double(i) * (width + 8), card.y + 344, width, 32),
                    state: state.focusedValue == value ? .focused : .normal, action: .choose,
                    value: value, into: &list)
            }
        } else if index == 85 {
            UICartesianChart.draw(
                model.forecastFrame(
                    at: p.hintTime, seen: state.compactSeen[key], reduced: p.reduceMotion), id: id,
                in: body, selectedIndex: selected, focused: focused, into: &list)
            let ranges = [7, 30, 90], start = list.hits.count,
                values = ranges.map { id + ".range.\($0)" }
            UIControls.segments(
                ["7D", "30D", "90D"], selected: ranges.firstIndex(of: model.range) ?? 1,
                in: Rect(card.x + 20, card.y + 344, card.width - 40, 40), values: values,
                focused: values.firstIndex(of: state.focusedValue ?? ""),
                position: p.forecastRangePosition, into: &list)
            for i in start..<list.hits.count {
                list.hits[i].accessibility.role = .radio
                list.hits[i].accessibility.checked = ranges[i - start] == model.range
            }
        } else if index == 86 {
            UICartesianChart.draw(
                model.comboFrame(
                    at: p.hintTime, seen: state.compactSeen[key], reduced: p.reduceMotion), id: id,
                in: body, selectedIndex: selected, focused: focused, into: &list)
            UIControls.button(
                "Replay motion", in: Rect(card.x + 20, card.y + 344, 140, 32),
                state: state.focusedValue == id + ".replay" ? .focused : .normal, action: .choose,
                value: id + ".replay", into: &list)
        } else {
            var group = HitRegion(
                body, .choose, id,
                accessibility: .init(
                    label: sparksSummary(model, selected: selected),
                    role: .group))
            group.accessibility.help =
                "Arrow keys inspect five ticker rows and four chart variants. Home and End jump to the ends; Escape clears inspection."
            list.hits.append(group)
            if UIControls.showsFocusOutlines, focused { list.commands.append(.roundedStroke(body.inset(1), 6, 1.5, .accent)) }
            UITickerTable.draw(
                model.tickerFrame(at: p.hintTime, reduced: p.reduceMotion), id: id,
                in: Rect(body.x, body.y, body.width, 198),
                selectedIndex: selected.flatMap { $0 < 5 ? $0 : nil }, focused: focused,
                reveal: reveal, accessible: false, into: &list)
            let modes: [UISparkChart.Variant] = [.line, .bars, .winloss, .area],
                names = ["Line · min / max", "Bars", "Win / loss", "Area · target 55"]
            for i in 0..<4 {
                let tile = sparkTile(i, in: body)
                list.commands.append(
                    .roundedStroke(tile, 7, 1, selected == i + 5 ? .accent : .line))
                list.text(names[i], tile.x + 8, tile.y + 5, tile.width - 16, size: 10, ink: .muted)
                UISparkChart.draw(
                    model.variantsFrame(at: p.hintTime, reduced: p.reduceMotion),
                    in: Rect(tile.x + 8, tile.y + 24, tile.width - 16, 42), variant: modes[i],
                    color: i == 0 ? .muted : .accent, minMax: i == 0, target: i == 3 ? 55 : nil,
                    reveal: reveal, accessible: false, into: &list)
                list.hits.append(
                    HitRegion(tile, .choose, id + ".\(i+5)", accessibility: .init(hidden: true)))
            }
            UIControls.button(
                "Replay motion", in: Rect(card.x + 20, card.y + 492, 132, 32),
                state: state.focusedValue == id + ".replay" ? .focused : .normal, action: .choose,
                value: id + ".replay", into: &list)
            UIControls.toggle(
                "Live", on: model.live, in: Rect(card.x + 172, card.y + 492, card.width - 192, 32),
                state: state.focusedValue == id + ".live" ? .focused : .normal,
                position: p.sparkLivePosition, action: .choose, value: id + ".live", into: &list)
            list.hits[list.hits.count - 1].accessibility.role = .checkbox
            list.hits[list.hits.count - 1].accessibility.checked = model.live
        }
        if index != 85 {
            list.text(
                index == 84
                    ? "Auto-play pauses outside the viewport"
                    : (index == 87
                        ? "Live updates pause when hidden · Arrow keys inspect"
                        : "← / → inspect · Home / End · Esc clears"), card.x + 20,
                card.y + (index == 87 ? 536 : 382), card.width - 40, size: 10, ink: .muted)
        }
    }
}
