import StingRender
import Foundation
import OneShotUI

/// Fixed showcase data and the source's shared Park–Miller generator order.
/// Reference generators are data; they do not run JavaScript in the native app.
public struct UILibraryStatisticalExamples: Sendable {
    private var seed: Int64 = 11
    public private(set) var errors: [UIStatisticalGroup] = []
    public private(set) var boxes: [UIStatisticalGroup] = []
    public private(set) var density: [Double] = []
    public private(set) var regression: [UIChartVertex] = []
    public private(set) var forest: [UIForestRow] = []
    public static let initial = Self()
    public init() {
        resampleErrors()
        resampleRegression()
        resampleBoxes()
        resampleDensity()
        resampleForest()
    }
    private mutating func random() -> Double {
        seed = (seed * 16807) % 2147483647
        return Double(seed) / 2147483647
    }
    private mutating func normal() -> Double {
        sqrt(-2 * log(random() + 1e-9)) * cos(6.2832 * random())
    }
    public mutating func resampleErrors() {
        let names = ["Control", "Variant A", "Variant B", "Variant C"], means = [42.0, 51, 47, 56],
            colors: [Ink] = [.muted, .accent, .syntaxNumber, .syntaxString]
        errors = names.indices.map { i in
            let count = 18 + Int(floor(random() * 20)),
                values = (0..<count).map { _ in means[i] + normal() * (8 + Double(i) * 1.5) }
            return UIStatisticalGroup(label: names[i], values: values, color: colors[i])
        }
    }
    public mutating func resampleBoxes() {
        let names = ["Mon", "Tue", "Wed", "Thu"], centers = [30.0, 40, 34, 46],
            deviations = [6.0, 8, 5, 7],
            colors: [Ink] = [.accent, .syntaxNumber, .syntaxString, .warning]
        boxes = names.indices.map { i in
            var values = (0..<80).map { _ in centers[i] + normal() * deviations[i] }
            for _ in 0..<2 {
                let sign = random() < 0.5 ? -1.0 : 1.0
                values.append(centers[i] + sign * (22 + random() * 8))
            }
            return UIStatisticalGroup(
                label: names[i], values: values.map { max(2, min(78, $0)) }, color: colors[i])
        }
    }
    public mutating func resampleDensity() {
        density = (0..<400).map { _ in random() < 0.7 ? 48 + normal() * 8 : 70 + normal() * 6 }
    }
    public mutating func resampleRegression() {
        let intercept = 12 + random() * 6, slope = 1.4 + random() * 0.8
        regression = (0..<46).map { _ in
            let x = random() * 40 + 2
            return UIChartVertex(x, intercept + slope * x + normal() * (6 + x * 0.12))
        }
    }
    public mutating func resampleForest() {
        forest = ["New users", "Returning", "Mobile", "Desktop", "EU", "US"].map { label in
            let se = 0.015 + random() * 0.03
            return UIForestRow(label, effect: 0.035 + normal() * 0.035, se: se)
        }
    }
}
