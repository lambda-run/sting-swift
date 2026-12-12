import OneShotUI
import Foundation

/// Shared resource/gallery chart: explicit axes, bounded marks, accessible
/// summaries and a lossless data export. Finite inputs never overflow scaling.
public enum UIChart {
    public struct Prepared: Sendable {
        fileprivate let chart: Plot
        fileprivate let ordered: [[Plot.Point]]
        fileprivate let xd, yd: Domain
        fileprivate let count: Int
        fileprivate let text, description: String
        public init(_ chart: Plot) throws {
            try chart.validate()
            self.chart = chart
            let points = chart.series.flatMap(\.points)
            xd = Domain(points.map(\.x))
            yd = Domain(points.map(\.y), includeZero: true)
            count = points.count
            ordered = chart.series.map { series in
                series.points.enumerated().sorted {
                    $0.element.x == $1.element.x
                        ? $0.offset < $1.offset : $0.element.x < $1.element.x
                }.map(\.element)
            }
            text = UIChart.data(chart)
            description = UIChart.summary(chart)
        }
    }
    private static let cache = ChartSourceCache()
    public static func prepare(source: String) throws -> Prepared { try cache.prepared(source) }
    fileprivate struct Domain: Sendable {
        let low, high, scale: Double
        let constant: Bool
        init(_ values: [Double], includeZero: Bool = false) {
            let minimum = values.min() ?? 0, maximum = values.max() ?? 0
            let lower = includeZero ? min(0, minimum) : minimum,
                upper = includeZero ? max(0, maximum) : maximum
            if includeZero && lower == upper {
                scale = 1
                low = 0
                high = 1
                constant = false
                return
            }
            scale = max(max(abs(lower), abs(upper)), Double.leastNormalMagnitude)
            low = lower / scale
            high = upper / scale
            constant = lower == upper
        }
        func fraction(_ value: Double) -> Double {
            constant ? 0.5 : min(1, max(0, (value / scale - low) / (high - low)))
        }
        func value(_ fraction: Double) -> Double {
            (low * (1 - fraction) + high * fraction) * scale
        }
    }
    public static func number(_ value: Double) -> String {
        if value == 0 { return "0" }
        if abs(value) >= 1_000_000 || abs(value) < 0.001 {
            return String(format: "%.2g", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        return String(format: "%.3g", locale: Locale(identifier: "en_US_POSIX"), value)
    }
    public static func data(_ plot: Plot) -> String {
        func field(_ text: String) -> String {
            text.contains(where: { "\t\n\r\"".contains($0) })
                ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
        }
        var rows = ["Series\t" + field(plot.xLabel ?? "X") + "\t" + field(plot.yLabel ?? "Y")]
        for series in plot.series {
            for point in series.points {
                rows.append(field(series.name) + "\t" + String(point.x) + "\t" + String(point.y))
            }
        }
        return rows.joined(separator: "\n")
    }
    public static func summary(_ plot: Plot) -> String {
        var parts = [
            plot.title ?? "Chart",
            "\(plot.series.count) series, \(plot.series.reduce(0,{$0+$1.points.count})) measurements.",
        ]
        if let label = plot.xLabel { parts.append("X: " + label + ".") }
        if let label = plot.yLabel { parts.append("Y: " + label + ".") }
        for series in plot.series {
            let xs = series.points.map(\.x), ys = series.points.map(\.y)
            if let xmin = xs.min(), let xmax = xs.max(), let ymin = ys.min(), let ymax = ys.max() {
                parts.append(
                    "\(series.name), \(series.style.rawValue), \(xs.count) measurements. X \(number(xmin)) to \(number(xmax)); Y \(number(ymin)) to \(number(ymax))."
                )
            } else {
                parts.append(series.name + ", no measurements.")
            }
        }
        parts.append("Copy data exports every measurement as tab-separated values.")
        return parts.joined(separator: " ")
    }
    public static func draw(
        _ chart: Plot, namespace: String = "", sourceAction: UIContentState.Action<HitAction>? = nil,
        focused: Bool = false,
        in rect: Rect, into list: inout DisplayList
    ) {
        do {
            draw(
                try Prepared(chart), namespace: namespace, sourceAction: sourceAction,
                focused: focused, in: rect, into: &list)
        } catch {
            UIContentState.draw(
                "Couldn’t display chart", detail: error.localizedDescription, kind: .failure,
                in: rect, action: sourceAction, focused: focused, into: &list)
        }
    }
    public static func draw(
        _ prepared: Prepared, namespace: String = "", sourceAction: UIContentState.Action<HitAction>? = nil,
        focused: Bool = false,
        in rect: Rect, into list: inout DisplayList
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let chart = prepared.chart, viewport = rect.clipped(to: Rect(0, 0, list.width, list.height))
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        guard prepared.count > 0 else {
            UIContentState.draw(
                "No measurements yet",
                detail: "Add measurements to the chart source to see them here.", icon: .chart,
                in: rect, action: sourceAction, focused: focused, into: &list)
            return
        }
        let copyID = UIDocumentControls.identity(namespace: namespace, kind: "chart", index: 0)
        let text = prepared.text
        guard rect.width >= 210, rect.height >= 210 else {
            let first = list.hits.count
            UIContentState.draw(
                "Chart needs more room",
                detail:
                    "Widen or expand this pane to read the axes. Copy data includes every measurement.",
                icon: .chart, in: rect,
                action: .init("Copy data", .copyText, value: text), focused: focused, into: &list)
            for index in first..<list.hits.count where list.hits[index].action == .copyText {
                list.hits[index].keyboardID = copyID
                list.hits[index].accessibility.label = "Copy chart data"
            }
            return
        }
        let inset = rect.width >= 420 ? 20.0 : 12, body = rect.inset(inset)
        let stacked = body.width < 300, header = stacked ? 60.0 : 32
        let copy = Rect(body.x + body.width - 90, body.y + (stacked ? 26 : 0), 90, 30)
        list.text(
            chart.title?.isEmpty == false ? chart.title! : "Chart", body.x, body.y + 3,
            stacked ? body.width : max(1, body.width - 104), size: 14)
        UIDocumentControls.copy(
            "Copy data", label: "Copy chart data", value: text, id: copyID, in: copy,
            viewport: viewport, into: &list)
        let columns = body.width >= 500 ? 3 : (body.width >= 260 ? 2 : 1)
        let available =
            body.height - header - (chart.yLabel == nil ? 0 : 18) - (chart.xLabel == nil ? 22 : 42)
            - 44
        let
            rows = min(
                max(1, min(3, Int(available / 18))), (chart.series.count + columns - 1) / columns),
            legendHeight = Double(rows) * 18
        let hidden = chart.series.count > rows * columns
        let footer = legendHeight + (chart.xLabel == nil ? 22 : 42)
        let unit = chart.yLabel == nil ? 0.0 : 18
        let plot = Rect(
            body.x + 58, body.y + header + unit + 8, max(1, body.width - 66),
            max(28, body.height - header - unit - footer - 16))
        if let label = chart.yLabel {
            list.text(label, body.x, body.y + header, body.width, size: 10, ink: .muted)
        }
        let xd = prepared.xd, yd = prepared.yd
        let xInset = min(20, plot.width / 8), yInset = 4.0
        func x(_ value: Double) -> Double {
            plot.x + xInset + xd.fraction(value) * (plot.width - 2 * xInset)
        }
        func y(_ value: Double) -> Double {
            plot.y + plot.height - yInset - yd.fraction(value) * (plot.height - 2 * yInset)
        }
        let ySteps = plot.height >= 140 ? 4 : 2, xSteps = plot.width >= 400 ? 4 : 2
        for i in 0...ySteps {
            let t = Double(i) / Double(ySteps), value = yd.value(t),
                py =
                    yd.constant
                    ? plot.y + plot.height - yInset - t * (plot.height - 2 * yInset) : y(value)
            list.commands.append(.line(plot.x, py, plot.x + plot.width, py, 0.75, .line))
            list.commands.append(
                .rightText(Rect(body.x, py - 7, 50, 15), number(value), 9, .muted, true))
        }
        for i in 0...xSteps {
            let t = Double(i) / Double(xSteps), value = xd.value(t)
            if xd.constant && i != xSteps / 2 { continue }
            let px = xd.constant ? x(value) : plot.x + xInset + t * (plot.width - 2 * xInset)
            let width = min(64, plot.width / Double(xSteps)),
                left = min(plot.x + plot.width - width, max(plot.x, px - width / 2))
            list.commands.append(
                .centerText(
                    Rect(left, plot.y + plot.height + 5, width, 15), number(value), 9, .muted, true)
            )
        }
        list.commands.append(.clip(plot))
        let firstMark = list.commands.count
        var marks: [ChartMark] = []
        func mark(
            _ id: String, _ kind: ChartMark.Kind, _ px: Double, _ py: Double, _ px2: Double = 0,
            _ py2: Double = 0, _ ink: Ink, _ thickness: Double = 2
        ) {
            let secondX =
                kind == .bar ? px2 / plot.width : (kind == .line ? (px2 - plot.x) / plot.width : 0)
            let secondY = kind == .bar || kind == .line ? (py2 - plot.y) / plot.height : 0
            marks.append(
                ChartMark(
                    id, kind, x: (px - plot.x) / plot.width, y: (py - plot.y) / plot.height,
                    x2: secondX, y2: secondY, ink: ink, thickness: thickness))
        }
        let zero = y(0)
        mark("axis.zero", .line, plot.x, zero, plot.x + plot.width, zero, .muted, 1)
        let colors: [Ink] = [
            .accent, .syntaxNumber, .syntaxString, .success, .danger, .warning, .text, .muted,
        ]
        let bars = chart.series.indices.filter { chart.series[$0].style == .bar }
        let barX = Array(Set(bars.flatMap { chart.series[$0].points.map { x($0.x) } })).sorted()
        let gaps = zip(barX, barX.dropFirst()).map { $1 - $0 }.filter { $0 > 0 }
        let groupWidth = min(36, (gaps.min() ?? plot.width / 3) * 0.7)
        var names: [String: Int] = [:]
        for (index, series) in chart.series.enumerated() {
            let color = colors[index % colors.count]
            let occurrence = names[series.name, default: 0]
            names[series.name] = occurrence + 1
            let seriesID =
                "\(series.name.utf8.count):\(series.name):\(occurrence):\(series.style.rawValue):"
            var duplicates: [Double: Int] = [:]
            let ordered =
                series.style == .line
                ? linePoints(prepared.ordered[index], domain: xd, width: plot.width)
                : prepared.ordered[index]
            for (j, point) in ordered.enumerated() {
                let px = x(point.x), py = y(point.y)
                let duplicate = duplicates[point.x, default: 0]
                duplicates[point.x] = duplicate + 1
                let id =
                    seriesID + String(point.x == 0 ? UInt64(0) : point.x.bitPattern)
                    + ":\(duplicate):"
                func marker() {
                    let kind: ChartMark.Kind = index < 8 ? .dot : .square
                    mark(id + kind.rawValue, kind, px, py, 0, 0, color)
                }
                switch series.style {
                case .scatter: marker()
                case .bar:
                    let width = groupWidth / Double(max(1, bars.count)),
                        slot = bars.firstIndex(of: index) ?? 0
                    let gap = point.y == 0 ? 0 : min(0.5, width * 0.15)
                    mark(
                        id + "bar", .bar, px - groupWidth / 2 + Double(slot) * width + gap, py,
                        max(0, width - 2 * gap), zero, color)
                case .line:
                    if j > 0 {
                        let old = ordered[j - 1]
                        mark(id + "line", .line, x(old.x), y(old.y), px, py, color)
                    }
                    if ordered.count <= 48 || j == 0 || j == ordered.count - 1 { marker() }
                }
            }
        }
        list.commands += marks.map { $0.command(in: plot) }
        if !namespace.isEmpty {
            if list.chartRegions == nil { list.chartRegions = [] }
            list.chartRegions?.append(
                ChartRegion(
                    id: namespace, plot: plot, lower: firstMark, upper: list.commands.count,
                    marks: marks))
        }
        list.commands.append(.unclip)
        if let label = chart.xLabel {
            list.commands.append(
                .centerText(
                    Rect(plot.x, plot.y + plot.height + 24, plot.width, 16), label, 10, .muted,
                    false))
        }
        let legendTop = plot.y + plot.height + (chart.xLabel == nil ? 26 : 46),
            cell = body.width / Double(columns)
        let capacity = rows * columns,
            visible = min(chart.series.count, max(1, capacity - (hidden ? 1 : 0)))
        for index in 0..<visible {
            let series = chart.series[index], left = body.x + Double(index % columns) * cell,
                top = legendTop + Double(index / columns) * 18, color = colors[index % colors.count]
            let swatch = Rect(left, top + 4, 7, 7)
            list.commands.append(index < 8 ? .ellipse(swatch, color) : .fill(swatch, color))
            let name = series.name.isEmpty ? "Series \(index+1)" : series.name
            list.text(
                name + (hidden && capacity == 1 ? " · +\(chart.series.count-visible)" : ""),
                left + 13, top, max(0, cell - 21), size: 10, ink: .muted)
        }
        if hidden && capacity > 1 {
            let index = visible, left = body.x + Double(index % columns) * cell,
                top = legendTop + Double(index / columns) * 18
            list.text(
                "+\(chart.series.count-visible) more · Copy data", left, top, cell - 8, size: 10,
                ink: .muted)
        }
        let status = HitRegion(
            body.clipped(to: viewport), .feedbackStatus, prepared.description,
            accessibility: .init(label: chart.title ?? "Chart"))
        list.hits.append(status)
    }
    // Keep each pixel column's first/last and both vertical extrema in source
    // order. Spikes survive dense rendering; clipboard values are never sampled.
    private static func linePoints(_ points: [Plot.Point], domain: Domain, width: Double) -> [Plot
        .Point]
    {
        guard points.count > Int(width) * 4 else { return points }
        var result: [Plot.Point] = [], bucket = -1, first = 0, last = 0, minimum = 0, maximum = 0
        func flush() {
            for index in Set([first, last, minimum, maximum]).sorted() {
                result.append(points[index])
            }
        }
        for (index, point) in points.enumerated() {
            let next = Int(domain.fraction(point.x) * max(1, width))
            if next != bucket {
                if bucket >= 0 { flush() }
                bucket = next
                first = index
                minimum = index
                maximum = index
            } else {
                if point.y < points[minimum].y { minimum = index }
                if point.y > points[maximum].y { maximum = index }
            }
            last = index
        }
        if bucket >= 0 { flush() }
        return result
    }
}

/// Source identity invalidates parsed/sorted data and copy payloads together.
/// Cached preparation is shared across widths and retains bounded source bytes.
private final class ChartSourceCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: UIChart.Prepared] = [:], order: [String] = []
    private var bytes = 0
    func prepared(_ source: String) throws -> UIChart.Prepared {
        if let cached = lock.withLock({ entries[source] }) { return cached }
        let
            prepared = try UIChart.Prepared(
                JSONDecoder().decode(Plot.self, from: Data(source.utf8))), size = source.utf8.count
        guard size <= 8 * 1024 * 1024 else { return prepared }
        lock.withLock {
            guard entries[source] == nil else { return }
            while !order.isEmpty && (order.count >= 8 || bytes + size > 8 * 1024 * 1024) {
                let old = order.removeFirst()
                entries.removeValue(forKey: old)
                bytes -= old.utf8.count
            }
            entries[source] = prepared
            order.append(source)
            bytes += size
        }
        return prepared
    }
}
