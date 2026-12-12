import Foundation
@testable import OneShotUI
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
        // Retain model state across wheel deltas just as the native catalog does.
        var scrollState = UILibraryState(), scrollMotion = ControlMotion()
        var options = GalleryRenderOptions()
        options.defersDocumentPreparation = true
        let width = 1280.0, height = 900.0
        let bottom = max(0, UILibrary.contentHeight(width: width) - height)
        let steps = max(1, Int(ceil(bottom / 24)))
        var preparation: [Double] = [], drawing: [Double] = [], frames: [Double] = []
        for index in 0...steps {
            let offset = bottom * Double(index) / Double(steps), time = 10 + Double(index) / 60
            let start = ProcessInfo.processInfo.systemUptime
            scrollMotion.beginFrame(at: time, reducedMotion: false)
            let visible = UILibrary.geometry(width: width).visibleComponents(
                height: height, scroll: offset)
            let presentation = UILibraryPresentation(
                state: scrollState, at: time, motion: &scrollMotion, visibleComponents: visible)
            let frame = UILibrary.prepare(
                state: &scrollState, width: width, height: height, scroll: offset,
                options: options, presentation: presentation)
            let prepared = ProcessInfo.processInfo.systemUptime
            let list = UILibrary.draw(frame)
            scrollMotion.endFrame()
            let end = ProcessInfo.processInfo.systemUptime
            checksum += list.commands.count + list.hits.count
            if index >= 10 {
                preparation.append((prepared - start) * 1000)
                drawing.append((end - prepared) * 1000)
                frames.append((end - start) * 1000)
            }
        }
        for (name, samples) in [
            ("scroll-preparation", preparation), ("scroll-drawing", drawing),
            ("scroll-composition", frames),
        ] {
            let sorted = samples.sorted()
            results.append([
                "scenario": name, "width": width, "height": height,
                "scroll_distance": bottom, "samples": sorted.count,
                "median_ms": sorted[sorted.count / 2], "p95_ms": sorted[sorted.count * 95 / 100],
                "p99_ms": sorted[sorted.count * 99 / 100],
            ])
        }
        for groupBy in ["", "status"] {
            let box = Rect(0, 0, 860, 850)
            var grid = UILibraryDataGridState(kind: .large)
            grid.prepare(in: box, viewport: box, at: 0)
            guard var model = grid.model else { preconditionFailure("Grid fixture did not mount") }
            if !groupBy.isEmpty {
                model.setGroupBy(groupBy)
                grid.synchronize(model: model, at: 0)
            }
            guard let rows = grid.view?.layout?.rowsViewport else {
                preconditionFailure("Grid fixture has no scroll viewport")
            }
            var samples: [Double] = []
            for event in 1...270 {
                let time = Double(event) / 120
                let start = ProcessInfo.processInfo.systemUptime
                let result = grid.scrollResult(
                    by: event % 90 < 45 ? 12 : -12, x: rows.x + 100, y: rows.y + 55, at: time)
                grid.prepare(in: box, viewport: box, at: time + 0.0001)
                var list = DisplayList(width: box.width, height: box.height)
                grid.draw(in: box, into: &list)
                let end = ProcessInfo.processInfo.systemUptime
                checksum += list.commands.count + list.hits.count + (result.handled ? 1 : 0)
                if event > 30 { samples.append((end - start) * 1000) }
            }
            samples.sort()
            results.append([
                "scenario": "data-grid-scroll", "rows": model.rows.count, "group_by": groupBy,
                "samples": samples.count, "median_ms": samples[samples.count / 2],
                "p95_ms": samples[samples.count * 95 / 100],
            ])
        }
        let data = try JSONSerialization.data(
            withJSONObject: [
                "measurement":
                    "CPU-only layout and composition, including wheel handling for the data grid",
                "checksum": checksum, "results": results,
            ], options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }
}
