import StingRender
import Foundation
import OneShotUI

public struct UILibraryCatalogState: Sendable {
    public var treemapAuto = false
    public var live = true
    public private(set) var range = 30
    public private(set) var items = UILibraryCatalogData.treemap
    public private(set) var tree: UITreemap.Snapshot
    public private(set) var forecast: UICartesianChart.Snapshot
    public private(set) var combo: UICartesianChart.Snapshot
    public private(set) var tickers: UITickerTable.Snapshot
    public private(set) var variants: UISparkChart.Snapshot
    public var selected: [String: Int] = [:]
    public private(set) var changedAt: [String: Double] = [:]
    private var previousTree: UITreemap.Snapshot
    private var previousTickers: UITickerTable.Snapshot
    private var previousVariants: UISparkChart.Snapshot
    private var treeSize = UIChartVertex(444, 204)
    private var tickerRows = UILibraryCatalogData.tickers
    private var variantValues = UILibraryCatalogData.sparkVariants
    private var seed: Int64 = 37
    public static let initial = Self()
    public init() {
        tree = UITreemap.snapshot(items: UILibraryCatalogData.treemap, in: Rect(0, 0, 444, 204))
        previousTree = tree
        forecast = Self.forecastSnapshot(30)
        combo = UICartesianChart.snapshot(
            rows: UILibraryCatalogData.combo, series: UILibraryCatalogData.comboSeries,
            rightFormat: .percent(scale: 0.01, digits: 0))
        tickers = UITickerTable.snapshot(UILibraryCatalogData.tickers)
        previousTickers = tickers
        variants = UISparkChart.snapshot(UILibraryCatalogData.sparkVariants)
        previousVariants = variants
    }
    private static func forecastSnapshot(_ range: Int) -> UICartesianChart.Snapshot {
        UICartesianChart.snapshot(
            rows: UILibraryCatalogData.forecast[range] ?? [],
            series: UILibraryCatalogData.forecastSeries,
            band: .init(lower: "lo", upper: "hi", label: "80% range"), includeZero: false,
            leftFormat: .init(digits: 1))
    }
    private static func progress(
        at time: Double, since began: Double?, duration: Double = 0.65, reduced: Bool
    ) -> Double {
        guard !reduced, let began else { return 1 }
        var spring = ControlSpring(0, style: .init(response: duration, damping: 0.85))
        spring.retarget(1, at: 0)
        spring.advance(to: max(0, time - began))
        return min(1, max(0, spring.value))
    }
    private mutating func random() -> Double {
        seed = (seed * 16807) % 2147483647
        return Double(seed) / 2147483647
    }
    public func treeFrame(at time: Double, seen: Double?, reduced: Bool) -> UITreemap.Snapshot {
        UITreemap.interpolate(
            from: previousTree, to: tree,
            progress: Self.progress(at: time, since: changedAt["treemap"], reduced: reduced))
    }
    public func forecastFrame(at time: Double, seen: Double?, reduced: Bool)
        -> UICartesianChart.Snapshot
    {
        UICartesianChart.interpolated(
            from: forecast.collapsed, to: forecast,
            progress: Self.progress(
                at: time, since: changedAt["forecast"] ?? seen, reduced: reduced))
    }
    public func comboFrame(at time: Double, seen: Double?, reduced: Bool)
        -> UICartesianChart.Snapshot
    {
        UICartesianChart.interpolated(
            from: combo.collapsed, to: combo,
            progress: Self.progress(at: time, since: seen, reduced: reduced))
    }
    public func tickerFrame(at time: Double, reduced: Bool) -> UITickerTable.Snapshot {
        UITickerTable.interpolated(
            from: previousTickers, to: tickers,
            progress: Self.progress(
                at: time, since: changedAt["sparks"], duration: 0.4, reduced: reduced))
    }
    public func variantsFrame(at time: Double, reduced: Bool) -> UISparkChart.Snapshot {
        UISparkChart.interpolated(
            from: previousVariants, to: variants,
            progress: Self.progress(
                at: time, since: changedAt["sparks"], duration: 0.4, reduced: reduced))
    }
    public mutating func prepareTree(in rect: Rect, at time: Double, seen: Double?, reduced: Bool) {
        guard treeSize != UIChartVertex(rect.width, rect.height) else { return }
        previousTree = treeFrame(at: time, seen: seen, reduced: reduced)
        treeSize = UIChartVertex(rect.width, rect.height)
        tree = UITreemap.snapshot(items: items, in: Rect(0, 0, rect.width, rect.height))
        changedAt["treemap"] = time
        if seen == nil { previousTree = tree }
    }
    public mutating func changeRange(_ value: Int, at time: Double) {
        guard [7, 30, 90].contains(value), range != value else { return }
        range = value
        forecast = Self.forecastSnapshot(value)
        selected["catalog.forecast"] = nil
        changedAt["forecast"] = time
    }
    public mutating func mutateTree(_ action: String, at time: Double, seen: Double?, reduced: Bool)
    {
        previousTree = treeFrame(at: time, seen: seen, reduced: reduced)
        var values = items.map(\.value)
        if action == "randomise" {
            values = values.map { _ in (4 + random() * 36).rounded() }
        } else if action == "grow" {
            let chosen = min(values.count - 1, Int(random() * Double(values.count)))
            values = values.enumerated().map { i, value in
                i == chosen
                    ? (value * (1.6 + random() * 0.8)).rounded()
                    : max(3, (value * (0.7 + random() * 0.25)).rounded())
            }
        } else if action == "shuffle", values.count > 1 {
            for i in stride(from: values.count - 1, through: 1, by: -1) {
                values.swapAt(i, min(i, Int(random() * Double(i + 1))))
            }
        }
        items = zip(items, values).map { UIChartSlice($0.0.label, $0.1, color: $0.0.color) }
        tree = UITreemap.snapshot(items: items, in: Rect(0, 0, treeSize.x, treeSize.y))
        changedAt["treemap"] = time
    }
    public mutating func autoTree(at time: Double, seen: Double?, reduced: Bool) {
        let actions = ["randomise", "grow", "shuffle", "grow"], index = min(3, Int(random() * 4))
        mutateTree(actions[index], at: time, seen: seen, reduced: reduced)
    }
    public mutating func tick(at time: Double, reduced: Bool) {
        previousTickers = tickerFrame(at: time, reduced: reduced)
        previousVariants = variantsFrame(at: time, reduced: reduced)
        tickerRows = tickerRows.map { row in
            let next = (row.prices.last ?? 0) * (1 + (random() - 0.48) * 0.025)
            return UITickerRow(
                symbol: row.symbol, name: row.name, prices: Array(row.prices.dropFirst()) + [next])
        }
        variantValues =
            Array(variantValues.dropFirst()) + [(variantValues.last ?? 0) + (random() - 0.48) * 8]
        tickers = UITickerTable.snapshot(tickerRows)
        variants = UISparkChart.snapshot(variantValues)
        changedAt["sparks"] = time
    }
}
