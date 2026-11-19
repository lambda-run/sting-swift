import Foundation
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// CPU layout/composition only. Does not measure Metal, presentation or input latency.
@main enum ProfileUILibrary {
    static func main() throws {
        var results: [[String: Any]] = [], checksum = 0
        var state = UILibraryState()
        let keys =
            ["donut", "gauge", "spark", "heat", "stats", "bubble", "bars", "calendar"]
            + UILibrary.comparisonKeys + UILibrary.distributionKeys + UILibrary.statisticsKeys
            + UILibrary.inferenceKeys + UILibrary.catalogKeys
        state.compactSeen = Dictionary(uniqueKeysWithValues: keys.map { ($0, 0.0) })
        for width in [1280.0, 920, 390] {
            let began = ProcessInfo.processInfo.systemUptime
            var total = 0.0
            for _ in 0..<100 {
                for index in 0..<UILibrary.componentCount {
                    total += UILibrary.card(index, width: width).y
                }
            }
            let placement = (ProcessInfo.processInfo.systemUptime - began) * 10
            checksum += Int(total.truncatingRemainder(dividingBy: 1000))
            results.append([
                "scenario": "all-card-rectangles", "width": width, "mean_ms": placement,
            ])
            for index in [0, 63, 80, 87] {
                var motion = ControlMotion(), samples: [Double] = []
                let scroll = max(
                    0,
                    min(
                        UILibrary.card(index, width: width).y - UILibrary.contentTop,
                        UILibrary.contentHeight(width: width) - 900))
                state.catalog.prepareTree(
                    in: UILibrary.catalogBody(84, width: width), at: 0, seen: nil, reduced: true)
                for frame in 0..<65 {
                    let time = 10 + Double(frame) / 60, start = ProcessInfo.processInfo.systemUptime
                    motion.beginFrame(at: time, reducedMotion: false)
                    let p = UILibraryPresentation(
                        state: state, hovered: index == 87 ? "catalog.sparks.\(frame%9)" : nil,
                        at: time, motion: &motion)
                    let list = UILibrary.draw(
                        state: state, width: width, height: 900, scroll: scroll, presentation: p,
                        defersDocumentPreparation: true)
                    motion.endFrame()
                    let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
                    checksum += list.commands.count + list.hits.count
                    if frame >= 5 { samples.append(elapsed) }
                }
                samples.sort()
                results.append([
                    "scenario": "composition", "card": index, "width": width,
                    "median_ms": samples[30], "p95_ms": samples[56],
                ])
            }
        }
        let data = try JSONSerialization.data(
            withJSONObject: [
                "measurement":
                    "CPU-only debug-module layout and composition; 60 warmed samples per viewport",
                "checksum": checksum, "results": results,
            ], options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }
}
