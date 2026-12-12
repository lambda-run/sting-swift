import Foundation
import Testing
import StingProtocol
import StingRender
import OneShotUICatalogSupport

struct ChartComponentTests {
    private func draw(_ chart: Plot, width: Double = 540, height: Double = 380) -> DisplayList {
        var list = DisplayList(width: width + 20, height: height + 40)
        UIChart.draw(chart, namespace: "chart", in: Rect(10, 20, width, height), into: &list)
        return list
    }
    @Test func emptyInvalidAndSmallChartsOfferUsefulBoundedStates() {
        let empty = draw(Plot(series: []))
        #expect(empty.hits.contains { $0.value.hasPrefix("No measurements yet.") })
        let invalid = draw(Plot(series: [.init("Bad", points: [.init(0, .infinity)])]))
        #expect(invalid.hits.contains { $0.value.hasPrefix("Couldn’t display chart.") })
        let chart = Plot(series: [.init("One", points: [.init(2, 3)])])
        for (width, height) in [(180.0, 120.0), (120, 68), (35, 35)] {
            let list = draw(chart, width: width, height: height), rect = Rect(10, 20, width, height)
            #expect(list.hits.contains { $0.value.hasPrefix("Chart needs more room.") })
            #expect(list.hits.allSatisfy { rect.contains($0.rect) })
            if width >= 120 && height >= 68 {
                #expect(
                    list.hits.contains {
                        UIDocumentControls.isCopy($0) && $0.value == UIChart.data(chart)
                    })
            }
        }
    }
    @Test func finiteExtremeAndConstantDomainsProduceFiniteGeometryAndVisibleSingletons() throws {
        let huge = Double.greatestFiniteMagnitude
        for values in [
            [-huge, 0, huge], [huge, huge], [0, 0],
            [Double.leastNonzeroMagnitude, 2 * Double.leastNonzeroMagnitude],
        ] {
            let chart = Plot(series: [.init("Range", points: values.map { .init($0, $0) })])
            let list = draw(chart)
            // JSON encoding rejects nonfinite numbers anywhere in command geometry.
            #expect(throws: Never.self) { _ = try JSONEncoder().encode(list) }
            #expect(
                list.commands.contains {
                    if case .ellipse(let r, let ink) = $0 {
                        ink.role == .accent && r.width > 0 && r.height > 0
                    } else {
                        false
                    }
                })
        }
        let single = draw(Plot(series: [.init("One", points: [.init(4, -2)])]))
        #expect(
            single.commands.filter {
                if case .ellipse(_, let ink) = $0 { ink.role == .accent } else { false }
            }.count >= 1)
    }
    @Test func copiedDataPreservesOrderPrecisionLabelsAndQuotedFields() throws {
        let chart = Plot(
            xLabel: "Time\tseconds", yLabel: "Value",
            series: [
                .init(
                    "A\"B\nC", style: .bar,
                    points: [.init(2.125, -4.5), .init(1, 0.000000123456789)])
            ])
        let expected =
            "Series\t\"Time\tseconds\"\tValue\n\"A\"\"B\nC\"\t2.125\t-4.5\n\"A\"\"B\nC\"\t1.0\t1.23456789e-07"
        #expect(UIChart.data(chart) == expected)
        for width in [180.0, 280, 800] {
            let list = draw(chart, width: width),
                hit = try #require(list.hits.first(where: UIDocumentControls.isCopy))
            #expect(hit.value == expected && hit.keyboardID == "document.chart:chart:0")
        }
        #expect(
            UIChart.summary(chart).contains("Time\tseconds")
                && UIChart.summary(chart).contains("A\"B\nC"))
    }
    @Test func signedGroupedBarsHaveSeparateBoundsAndNoLostNegativeValues() {
        let chart = Plot(series: [
            .init("First", style: .bar, points: [.init(1, -5), .init(2, 10)]),
            .init("Second", style: .bar, points: [.init(1, -3), .init(2, 8)]),
        ])
        let list = draw(chart)
        let bars = list.commands.compactMap { command -> Rect? in
            if case .rounded(let r, _, let ink) = command,
                ink.role == .accent || ink.role == .syntaxNumber
            {
                return r
            }
            return nil
        }
        #expect(bars.count == 4 && bars.allSatisfy { $0.width > 0 && $0.height > 0 })
        #expect(bars[0].x + bars[0].width <= bars[2].x)
        #expect(bars[0].y > bars[1].y && bars[2].y > bars[3].y)
    }
    @Test func legendsAndAxesAdaptToNarrowAndShortChartsAndRemainAccessible() throws {
        let chart = Plot(
            title: "Many series", xLabel: "Seconds", yLabel: "Measurements",
            series: (0..<16).map { .init("Series \($0)", points: [.init(1, Double($0))]) })
        for (width, height) in [(210.0, 210.0), (300, 500), (800, 400)] {
            let list = draw(chart, width: width, height: height), rect = Rect(10, 20, width, height)
            #expect(list.hits.allSatisfy { rect.contains($0.rect) })
            #expect(throws: Never.self) { _ = try JSONEncoder().encode(list) }
            let summary = try #require(list.hits.first { $0.action == .feedbackStatus })
            #expect(
                summary.value.contains("16 series, 16 measurements")
                    && summary.value.contains("Series 15"))
            #expect(
                summary.value.contains("X: Seconds") && summary.value.contains("Y: Measurements"))
            let labels = list.commands.compactMap {
                if case .text(let r, let text, _, _, _) = $0 { return (r, text) }
                return nil
            }
            #expect(labels.allSatisfy { rect.contains($0.0) })
            #expect(
                labels.contains { $0.1.contains("more · Copy data") || $0.1.contains(" · +15") })
            #expect(labels.contains { $0.1.hasPrefix("Series 0") })
        }
    }
    @Test func resourceRegistryUsesTheSameChartControlsAndEmptySourceRecovery() throws {
        let chart = Plot(title: "Actual plot", series: [.init("One", points: [.init(1, 2)])])
        let body = String(decoding: try JSONEncoder().encode(chart), as: UTF8.self)
        let node = ResourceNode(
            id: "plot", title: "Plot",
            content: .textFile(path: "/tmp/example.chart.json", body: body))
        var list = DisplayList(width: 500, height: 400)
        RendererRegistry().draw(
            node, snapshot: .init(nodes: [node]), in: Rect(0, 0, 500, 400), scroll: 0, into: &list)
        #expect(list.hits.first(where: UIDocumentControls.isCopy)?.value == UIChart.data(chart))
        #expect(
            list.hits.contains {
                $0.accessibility.label == "Actual plot" && $0.action == .feedbackStatus
            })
        let
            empty = ResourceNode(
                id: "empty", title: "Empty plot", content: .note(body: "{\"series\":[]}")),
            owner = PaneControlTarget("pane", "empty").encoded
        list = DisplayList(width: 500, height: 400)
        RendererRegistry().draw(
            empty, snapshot: .init(nodes: [empty]), in: Rect(0, 0, 500, 400), scroll: 0,
            view: .chart, owner: owner, into: &list)
        #expect(list.hits.contains { $0.action == .resourceText && $0.value == owner })
    }
    @Test func denseLinesPreserveSpikesAndExportEveryOriginalMeasurement() throws {
        let points = (0..<20_000).map { Plot.Point(Double($0), $0 == 10_013 ? 100 : 0) }
        let chart = Plot(series: [.init("Dense", points: points)]), list = draw(chart)
        let segments = list.commands.compactMap { command -> (Double, Double)? in
            if case .line(_, let y, _, let end, 2, let ink) = command, ink.role == .accent {
                return (y, end)
            }
            return nil
        }
        let grid = list.commands.compactMap { command -> Double? in
            if case .line(_, let y, _, _, _, let ink) = command, ink.role == .line { return y }
            return nil
        }
        #expect(segments.count < 3_000)
        #expect(segments.flatMap { [$0.0, $0.1] }.min() == grid.min())
        let copy = try #require(list.hits.first(where: UIDocumentControls.isCopy))
        #expect(
            copy.value == UIChart.data(chart) && copy.value.split(separator: "\n").count == 20_001)
        #expect(copy.value.contains("10013.0\t100.0"))
    }
    @Test func cachedPreparationTracksSourceChangesAcrossWidths() throws {
        let
            a =
                "{\"series\":[{\"name\":\"One\",\"style\":\"line\",\"points\":[{\"x\":1,\"y\":2}]}]}",
            b = a.replacingOccurrences(of: "\"y\":2", with: "\"y\":9")
        for (source, y) in [(a, "2.0"), (b, "9.0"), (a, "2.0")] {
            let prepared = try UIChart.prepare(source: source)
            for width in [260.0, 840] {
                var frame = DisplayList(width: width, height: 380)
                UIChart.draw(prepared, namespace: "same", in: Rect(0, 0, width, 380), into: &frame)
                #expect(
                    frame.hits.first(where: UIDocumentControls.isCopy)?.value
                        == "Series\tX\tY\nOne\t1.0\t" + y)
            }
        }
    }
    @Test func subpixelBarGroupsDoNotCoverAdjacentSeries() {
        let points = [Plot.Point(0, 2), .init(1, 3), .init(1_000_000_000, 4)]
        let chart = Plot(series: [
            .init("A", style: .bar, points: points), .init("B", style: .bar, points: points),
        ])
        let bars = draw(chart).commands.compactMap { command -> Rect? in
            if case .rounded(let rect, _, let ink) = command,
                ink.role == .accent || ink.role == .syntaxNumber
            {
                return rect
            }
            return nil
        }
        #expect(bars.count == 6)
        for index in 0..<3 { #expect(bars[index].x + bars[index].width <= bars[index + 3].x) }
    }
    @Test func compactGalleryRetainsBothSeriesNames() {
        let list = draw(UILibrary.chartExample(0), width: 318, height: 222)
        let labels = list.commands.compactMap {
            if case .text(_, let text, _, _, _) = $0 { return text }
            return nil
        }
        #expect(labels.contains("Current") && labels.contains("Previous"))
        #expect(!labels.contains { $0.contains("more · Copy data") })
    }
}
