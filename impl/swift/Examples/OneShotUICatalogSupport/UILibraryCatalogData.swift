import StingRender
import Foundation
import OneShotUI

public enum UILibraryCatalogData {
    public static let treemap: [UIChartSlice] = [
        .init("Engineering", 42, color: .accent), .init("Sales", 24, color: .syntaxNumber),
        .init("Design", 14, color: .syntaxString), .init("Ops", 11, color: .muted),
        .init("Other", 9, color: .line),
    ]
    public static let forecast: [Int: [UICartesianRow]] = {
        var seed = 5
        func random() -> Double {
            seed = (seed * 9301 + 49297) % 233280
            return Double(seed) / 233280
        }
        func tenth(_ x: Double) -> Double { (x * 10).rounded() / 10 }
        var output: [Int: [UICartesianRow]] = [:]
        for count in [7, 30, 90] {
            var value = 50.0, actual: [Double] = []
            for _ in 0..<count {
                value += (random() - 0.4) * 6
                actual.append(tenth(value))
            }
            let future = max(4, Int((Double(count) / 4).rounded()))
            var center = value, forecast: [Double] = [], lower: [Double] = [], upper: [Double] = []
            for i in 1...future {
                center += 0.9
                let width = 1.6 * sqrt(Double(i)) * (Double(count) / 30 + 1)
                forecast.append(tenth(center))
                lower.append(tenth(center - width))
                upper.append(tenth(center + width))
            }
            output[count] = (0..<(count + future)).map { i in
                let day = i - count + 1, label = day == 0 ? "Today" : "\(day>0 ? "+":"")\(day)d"
                let last = actual[count - 1], offset = i - count
                return UICartesianRow(
                    label,
                    values: [
                        "actual": i < count ? actual[i] : nil,
                        "forecast": day < 0 ? nil : (day == 0 ? last : forecast[offset]),
                        "lo": day < 0 ? nil : (day == 0 ? last : lower[offset]),
                        "hi": day < 0 ? nil : (day == 0 ? last : upper[offset]),
                    ])
            }
        }
        return output
    }()
    public static let forecastSeries: [UICartesianSeries] = [
        .init("actual", "Actual", type: .line, axis: .left, color: .muted, curve: .monotone),
        .init(
            "forecast", "Forecast", type: .line, axis: .left, color: .accent, dashed: true,
            curve: .monotone),
    ]
    public static let combo: [UICartesianRow] = {
        let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"],
            orders = [120.0, 150, 132, 170, 190, 90, 80],
            conversion = [3.1, 3.4, 3.2, 3.9, 4.2, 2.8, 2.6]
        return days.indices.map {
            UICartesianRow(days[$0], values: ["orders": orders[$0], "conv": conversion[$0]])
        }
    }()
    public static let comboSeries: [UICartesianSeries] = [
        .init("orders", "Orders", type: .bar, axis: .left, color: .muted),
        .init(
            "conv", "Conversion", type: .line, axis: .right, color: .accent, points: true,
            curve: .monotone),
    ]
    public static let tickers: [UITickerRow] = {
        let names = [
            ("NOVA", "Nova Systems", 142.3), ("QLX", "Quill Labs", 58.9), ("ARC", "Arcwise", 311.6),
            ("MRD", "Meridian Co", 23.4), ("HLX", "Helix Bio", 87.2),
        ]
        return names.enumerated().map { i, row in
            var seed = 100 + i, value = row.2 * 0.94, data: [Double] = []
            for _ in 0..<30 {
                seed = (seed * 16807) % 2147483647
                value *= 1 + (Double(seed) / 2147483647 - 0.48) * 0.03
                data.append(value)
            }
            data[29] = row.2
            return UITickerRow(symbol: row.0, name: row.1, prices: data)
        }
    }()
    public static let sparkVariants: [Double] = {
        var seed = 7, value = 50.0, data: [Double] = []
        for _ in 0..<28 {
            seed = (seed * 16807) % 2147483647
            value += (Double(seed) / 2147483647 - 0.48) * 8
            data.append(value)
        }
        return data
    }()
}

/// Offscreen time never accrues into a burst of autoplay events on return.
public struct UILibraryLiveSchedule: Sendable {
    public private(set) var deadlines: [String: Double] = [:]
    public init() {}
    public mutating func due(
        _ key: String, at time: Double, enabled: Bool, visible: Bool, interval: Double
    ) -> Bool {
        guard enabled, visible, time.isFinite, interval.isFinite, interval > 0 else {
            deadlines[key] = nil
            return false
        }
        guard let deadline = deadlines[key] else {
            deadlines[key] = time + interval
            return false
        }
        guard time >= deadline else { return false }
        deadlines[key] = time + interval
        return true
    }
    public var next: Double? { deadlines.values.min() }
    public mutating func reset() { deadlines = [:] }
}
