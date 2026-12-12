import StingRender
import Foundation
import OneShotUI

/// Snapshots cache sample statistics and KDE work outside the rendering loop.
public struct UILibraryStatisticsState: Sendable {
    public var examples: UILibraryStatisticalExamples
    public var errorMode: UIErrorBarChart.Mode = .confidence95
    public var boxMode: UIBoxViolinChart.Mode = .both
    public private(set) var bins = 18
    public private(set) var errors: UIErrorBarChart.Snapshot
    public private(set) var boxes: UIBoxViolinChart.Snapshot
    public private(set) var density: UIDensityHistogram.Snapshot
    public var prediction = true
    public private(set) var regression: UIRegressionChart.Snapshot
    public private(set) var forest: UIForestPlot.Snapshot
    private var previousErrors: UIErrorBarChart.Snapshot
    private var previousBoxes: UIBoxViolinChart.Snapshot
    private var previousDensity: UIDensityHistogram.Snapshot
    private var previousRegression: UIRegressionChart.Snapshot
    private var previousForest: UIForestPlot.Snapshot
    public private(set) var changedAt: [String: Double] = [:]
    public var selected: [String: Int] = [:]
    public var selectedOutlier: Int?
    public static let initial = Self()
    public init() {
        examples = .initial
        errors = UIErrorBarChart.snapshot(examples.errors, mode: .confidence95)
        boxes = UIBoxViolinChart.snapshot(examples.boxes, domain: 0...80)
        density = UIDensityHistogram.snapshot(values: examples.density, bins: 18, domain: 20...100)
        regression = UIRegressionChart.snapshot(
            points: examples.regression, xDomain: 0...44, yDomain: 0...110)
        forest = UIForestPlot.snapshot(rows: examples.forest, domain: -0.1...0.2)
        previousErrors = errors
        previousBoxes = boxes
        previousDensity = density
        previousRegression = regression
        previousForest = forest
    }
    /// useTween's cubic ease-out; new input starts from the visible snapshot.
    public static func progress(at time: Double, began: Double?, duration: Double, reduced: Bool)
        -> Double
    {
        guard !reduced, let began else { return 1 }
        let t = min(1, max(0, (time - began) / duration))
        return 1 - pow(1 - t, 3)
    }
    public func errorFrame(at time: Double, seen: Double?, reduced: Bool)
        -> UIErrorBarChart.Snapshot
    {
        let changed = changedAt["errors"]
        let progress = Self.progress(
            at: time, began: changed ?? seen, duration: 0.65, reduced: reduced)
        if progress == 1 { return errors }
        return UIErrorBarChart.interpolate(
            from: changed == nil ? UIErrorBarChart.collapsed(errors) : previousErrors, to: errors,
            progress: progress)
    }
    public func boxFrame(at time: Double, seen: Double?, reduced: Bool) -> UIBoxViolinChart.Snapshot
    {
        let changed = changedAt["box"]
        let progress = Self.progress(
            at: time, began: changed ?? seen, duration: 0.65, reduced: reduced)
        if progress == 1 { return boxes }
        return UIBoxViolinChart.interpolated(
            from: changed == nil ? boxes.collapsed : previousBoxes, to: boxes, progress: progress)
    }
    public func densityFrame(at time: Double, seen: Double?, reduced: Bool)
        -> UIDensityHistogram.Snapshot
    {
        let changed = changedAt["density"]
        let progress = Self.progress(
            at: time, began: changed ?? seen, duration: 0.45, reduced: reduced)
        if progress == 1 { return density }
        return UIDensityHistogram.interpolate(
            from: changed == nil ? UIDensityHistogram.collapsed(density) : previousDensity,
            to: density, progress: progress)
    }
    public mutating func changeErrors(
        mode: UIErrorBarChart.Mode? = nil, resample: Bool = false, at time: Double, seen: Double?,
        reduced: Bool
    ) {
        previousErrors = errorFrame(at: time, seen: seen, reduced: reduced)
        if let mode { errorMode = mode }
        if resample { examples.resampleErrors() }
        errors = UIErrorBarChart.snapshot(examples.errors, mode: errorMode)
        changedAt["errors"] = time
    }
    public func regressionFrame(at time: Double, seen: Double?, reduced: Bool)
        -> UIRegressionChart.Snapshot
    {
        let changed = changedAt["regression"]
        return UIRegressionChart.interpolated(
            from: changed == nil ? regression.collapsed : previousRegression, to: regression,
            progress: Self.progress(
                at: time, began: changed ?? seen, duration: 0.65, reduced: reduced))
    }
    public func forestFrame(at time: Double, seen: Double?, reduced: Bool) -> UIForestPlot.Snapshot
    {
        let changed = changedAt["forest"]
        return UIForestPlot.interpolate(
            from: changed == nil ? forest.collapsed : previousForest, to: forest,
            progress: Self.progress(
                at: time, began: changed ?? seen, duration: 0.65, reduced: reduced))
    }
    public mutating func resampleRegression(at time: Double, seen: Double?, reduced: Bool) {
        previousRegression = regressionFrame(at: time, seen: seen, reduced: reduced)
        examples.resampleRegression()
        regression = UIRegressionChart.snapshot(
            points: examples.regression, xDomain: 0...44, yDomain: 0...110)
        changedAt["regression"] = time
    }
    public mutating func resampleForest(at time: Double, seen: Double?, reduced: Bool) {
        previousForest = forestFrame(at: time, seen: seen, reduced: reduced)
        examples.resampleForest()
        forest = UIForestPlot.snapshot(rows: examples.forest, domain: -0.1...0.2)
        changedAt["forest"] = time
    }
    public mutating func resampleBoxes(at time: Double, seen: Double?, reduced: Bool) {
        previousBoxes = boxFrame(at: time, seen: seen, reduced: reduced)
        examples.resampleBoxes()
        boxes = UIBoxViolinChart.snapshot(examples.boxes, domain: 0...80)
        changedAt["box"] = time
    }
    public mutating func changeDensity(
        bins value: Int? = nil, resample: Bool = false, at time: Double, seen: Double?,
        reduced: Bool
    ) {
        let value = min(40, max(6, value ?? bins))
        guard value != bins || resample else { return }
        previousDensity = densityFrame(at: time, seen: seen, reduced: reduced)
        bins = value
        if resample { examples.resampleDensity() }
        density = UIDensityHistogram.snapshot(
            values: examples.density, bins: bins, domain: 20...100)
        changedAt["density"] = time
        selected["stat.density"] = nil
    }
}

public extension UILibrary {
    static let statisticsKeys = ["errors", "box", "density"]
    static func statisticsBody(_ index: Int, width: Double, scroll: Double = 0) -> Rect {
        let card = card(index, width: width, scroll: scroll)
        return Rect(card.x + 20, card.y + (index == 80 ? 76 : 122), card.width - 40, 190)
    }
    static func densitySlider(width: Double, scroll: Double = 0) -> UISliderLayout {
        let card = card(80, width: width, scroll: scroll)
        return UISliderLayout(in: Rect(card.x + 20, card.y + 296, card.width - 40, 40))
    }
    static func statisticsCard(
        _ index: Int, in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let key = statisticsKeys[index - 78], id = "stat." + key, model = state.statistics,
            rect = Rect(card.x + 20, card.y + (index == 80 ? 76 : 122), card.width - 40, 190)
        let parts = state.hoveredValue?.split(separator: ".").map(String.init) ?? []
        let hovered = parts.count >= 3 && parts[0] == "stat" && parts[1] == key
        let group =
            hovered ? Int(parts[2] == "outlier" && parts.count == 5 ? parts[3] : parts[2]) : nil
        let outlier = hovered && parts.count == 5 && parts[2] == "outlier" ? Int(parts[4]) : nil
        let selected = group ?? model.selected[id], focused = state.focusedValue == id
        let title =
            index == 78 ? "Error bars" : (index == 79 ? "Box and violin" : "Histogram and density")
        let subtitle =
            index == 78
            ? "Means with standard deviation or uncertainty."
            : (index == 79
                ? "Quartiles, distributions and visible outliers."
                : "Density, mean, median and one standard deviation.")
        list.commands.append(
            .styledText(
                Rect(card.x + 20, card.y + 18, card.width - 40, 22.4),
                [StyledTextRun(title, .text, style: TextStyle(bold: true))], 14, false))
        list.text(subtitle, card.x + 20, card.y + 44, card.width - 40, size: 11, ink: .muted)
        if index < 80 {
            let modes = index == 78 ? ["SD", "SE", "95% CI"] : ["Box", "Violin", "Both"]
            let
                selected =
                    index == 78
                    ? (model.errorMode == .sd ? 0 : (model.errorMode == .se ? 1 : 2))
                    : (model.boxMode == .box ? 0 : (model.boxMode == .violin ? 1 : 2)),
                start = list.hits.count
            let values = (0..<3).map { id + ".mode.\($0)" }
            UIControls.segments(
                modes, selected: selected, in: Rect(card.x + 20, card.y + 76, card.width - 40, 40),
                values: values, focused: values.firstIndex(of: state.focusedValue ?? ""),
                into: &list)
            for i in start..<list.hits.count {
                list.hits[i].accessibility.role = .radio
                list.hits[i].accessibility.checked = i - start == selected
            }
        }
        if chartBodyVisible(rect, height: list.height) {
            switch index {
            case 78:
                UIErrorBarChart.draw(
                    model.errorFrame(
                        at: p.hintTime, seen: state.compactSeen[key], reduced: p.reduceMotion),
                    id: id, in: rect, selectedIndex: selected, focused: focused, into: &list)
            case 79:
                UIBoxViolinChart.draw(
                    model.boxFrame(
                        at: p.hintTime, seen: state.compactSeen[key], reduced: p.reduceMotion),
                    id: id, in: rect, mode: model.boxMode, selectedIndex: selected,
                    selectedOutlier: group == nil ? model.selectedOutlier : outlier,
                    focused: focused, into: &list)
            default:
                UIDensityHistogram.draw(
                    model.densityFrame(
                        at: p.hintTime, seen: state.compactSeen[key], reduced: p.reduceMotion),
                    id: id, in: rect, selectedIndex: selected, focused: focused, into: &list)
            }
        }
        if index == 80 {
            list.text("Bins", card.x + 20, card.y + 276, 100, size: 12)
            list.commands.append(
                .rightText(
                    Rect(card.x + card.width - 80, card.y + 276, 60, 18), String(model.bins), 12,
                    .text, true))
            UISlider.draw(
                UISliderValue(Double(model.bins), range: 6...40), label: "Bins",
                id: "stat.density.bins",
                layout: UISliderLayout(in: Rect(card.x + 20, card.y + 296, card.width - 40, 40)),
                focused: state.focusedValue == "slider:stat.density.bins",
                action: .adjustSlider, into: &list)
        }
        UIControls.button(
            "Resample", in: Rect(card.x + 20, card.y + 344, 116, 32),
            state: state.focusedValue == id + ".resample" ? .focused : .normal, action: .choose,
            value: id + ".resample", into: &list)
        let note =
            index == 78
            ? (model.errorMode == .sd
                ? "SD: spread of the data"
                : (model.errorMode == .se
                    ? "SE: precision of the mean" : "95% confidence interval for the mean"))
            : (index == 79
                ? "Median, quartiles and 1.5 × IQR whiskers"
                : "← / → inspect · Drag the slider to change bins")
        list.text(note, card.x + 20, card.y + 382, card.width - 40, size: 10, ink: .muted)
    }
}
