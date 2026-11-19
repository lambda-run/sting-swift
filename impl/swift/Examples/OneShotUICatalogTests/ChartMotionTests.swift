import Foundation
import Testing
import StingProtocol
import StingRender
import OneShotUICatalogSupport

struct ChartMotionTests {
    private func chart(_ changed: Bool = false) -> Plot {
        Plot(
            title: "Chart",
            series: [
                .init("Current", points: [.init(1, changed ? 8 : 2), .init(2, changed ? 6 : 4)]),
                .init("Bounds", points: [.init(0, 0), .init(3, 10)]),
            ])
    }
    private func frame(
        _ chart: Plot, in rect: Rect = Rect(10, 20, 540, 380), canvasHeight: Double = 500
    ) -> DisplayList {
        var frame = DisplayList(width: 1000, height: canvasHeight)
        UIChart.draw(chart, namespace: "example", in: rect, into: &frame)
        return frame
    }
    private func centers(_ frame: DisplayList) -> [Double] {
        frame.commands.compactMap {
            if case .ellipse(let rect, let ink) = $0, ink.role == .accent, rect.width == 5,
                ink.a > 0.01
            {
                return rect.y + 2.5
            }
            return nil
        }
    }
    @Test func firstAndRestingFramesAreSettledAndConsumeOnlyPresentationMetadata() throws {
        var motion = UIChartMotion(), initial = frame(chart())
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let commands = try encoder.encode(initial.commands),
            copy = initial.hits.first(where: UIDocumentControls.isCopy)!.value
        motion.apply(to: &initial, at: 0)
        #expect(!motion.isAnimating && motion.trackedCount == 1 && initial.chartRegions == nil)
        #expect(try encoder.encode(initial.commands) == commands)
        #expect(initial.hits.first(where: UIDocumentControls.isCopy)?.value == copy)
        var idle = frame(chart())
        motion.apply(to: &idle, at: 10)
        #expect(!motion.isAnimating && centers(idle) == centers(initial))
    }
    @Test func changedDataInterpolatesAndInterruptedReversalKeepsDisplayedPosition() throws {
        var motion = UIChartMotion(), initial = frame(chart())
        motion.apply(to: &initial, at: 0)
        let original = centers(initial), target = centers(frame(chart(true)))
        var changed = frame(chart(true))
        motion.apply(to: &changed, at: 1)
        #expect(motion.isAnimating && centers(changed) == original)
        #expect(
            changed.hits.first(where: UIDocumentControls.isCopy)?.value == UIChart.data(chart(true))
        )
        var middle = frame(chart(true))
        motion.apply(to: &middle, at: 1.12)
        let shown = centers(middle)
        #expect(shown.count == 2)
        for index in shown.indices {
            #expect(shown[index] < original[index] && shown[index] > target[index])
        }
        var reversed = frame(chart())
        motion.apply(to: &reversed, at: 1.12)
        #expect(centers(reversed) == shown)
        var settled = frame(chart())
        motion.apply(to: &settled, at: 3)
        #expect(!motion.isAnimating && centers(settled) == original)
    }
    @Test func signedBarsRemainAttachedToTheirAnimatedZeroBaseline() {
        func data(_ y: Double) -> Plot {
            Plot(series: [
                .init("Current", style: .bar, points: [.init(1, y)]),
                .init("Bounds", points: [.init(0, -10), .init(2, 10)]),
            ])
        }
        var motion = UIChartMotion(), initial = frame(data(6))
        motion.apply(to: &initial, at: 0)
        var changed = frame(data(-4))
        motion.apply(to: &changed, at: 1)
        for time in [1.02, 1.08, 1.14, 1.2, 1.3] {
            var moving = frame(data(-4))
            motion.apply(to: &moving, at: time)
            let baseline = moving.commands.compactMap { command -> Double? in
                if case .line(_, let y, _, _, 1, let ink) = command, ink.role == .muted { return y }
                return nil
            }.first!
            for command in moving.commands {
                if case .rounded(let bar, _, let ink) = command, ink.role == .accent {
                    #expect(
                        abs(bar.y - baseline) < 0.0001
                            || abs(bar.y + bar.height - baseline) < 0.0001)
                }
            }
        }
    }
    @Test func styleChangesFadeOldMarksWithoutChangingCurrentCopyOrSummary() {
        var motion = UIChartMotion(), a = frame(UILibrary.chartExample(0))
        motion.apply(to: &a, at: 0)
        let next = UILibrary.chartExample(1)
        var b = frame(next)
        motion.apply(to: &b, at: 1)
        var mid = frame(next)
        motion.apply(to: &mid, at: 1.1)
        #expect(motion.isAnimating)
        #expect(mid.hits.first(where: UIDocumentControls.isCopy)?.value == UIChart.data(next))
        #expect(mid.hits.contains { $0.value == UIChart.summary(next) })
        #expect(
            mid.commands.contains {
                if case .rounded(_, _, let ink) = $0 {
                    ink.role == .accent && ink.a > 0 && ink.a < 1
                } else {
                    false
                }
            })
        var end = frame(next)
        motion.apply(to: &end, at: 3)
        #expect(!motion.isAnimating && centers(end).isEmpty)
    }
    @Test func clippedInactiveAndEmptyChartsReleaseMotionAndReappearSettled() {
        var motion = UIChartMotion(), a = frame(chart())
        motion.apply(to: &a, at: 0)
        var b = frame(chart(true))
        motion.apply(to: &b, at: 1)
        #expect(motion.isAnimating)
        var hidden = frame(chart(true), in: Rect(10, 900, 540, 380))
        motion.apply(to: &hidden, at: 1.1)
        #expect(!motion.isAnimating && motion.trackedCount == 0)
        var shown = frame(chart(true))
        motion.apply(to: &shown, at: 2)
        #expect(!motion.isAnimating && centers(shown) == centers(frame(chart(true))))
        var empty = frame(Plot(series: []))
        motion.apply(to: &empty, at: 3)
        #expect(motion.trackedCount == 0 && !motion.isAnimating)
        var active = frame(chart())
        motion.apply(to: &active, at: 4)
        motion.apply(to: &active, at: 5, active: false)
        #expect(motion.trackedCount == 0 && !motion.isAnimating)
    }
    @Test func reducedMotionResizeAndInvalidTimeSnapWithoutAContinuingTick() {
        var motion = UIChartMotion(), a = frame(chart())
        motion.apply(to: &a, at: 0)
        var b = frame(chart(true))
        motion.apply(to: &b, at: 1)
        var reduced = frame(chart(true))
        motion.apply(to: &reduced, at: 1.05, reduceMotion: true)
        #expect(!motion.isAnimating && centers(reduced) == centers(frame(chart(true))))
        var reverse = frame(chart())
        motion.apply(to: &reverse, at: 2)
        var resized = frame(chart(), in: Rect(10, 20, 760, 400))
        motion.apply(to: &resized, at: 2.05)
        #expect(
            !motion.isAnimating
                && centers(resized) == centers(frame(chart(), in: Rect(10, 20, 760, 400))))
        var invalid = frame(chart(true))
        motion.apply(to: &invalid, at: .infinity)
        #expect(!motion.isAnimating && motion.trackedCount == 0)
    }
    @Test func translatedPlotUsesCurrentBoundsWithoutRetargetingItsData() {
        var motion = UIChartMotion(), a = frame(chart())
        motion.apply(to: &a, at: 0)
        var b = frame(chart(true))
        motion.apply(to: &b, at: 1)
        var mid = frame(chart(true))
        motion.apply(to: &mid, at: 1.1)
        var moved = frame(chart(true), in: Rect(50, 70, 540, 380))
        motion.apply(to: &moved, at: 1.1)
        for (old, new) in zip(centers(mid), centers(moved)) {
            #expect(abs(new - old - 50) < 0.0001)
        }
    }
    @Test func duplicateNamesAndXValuesHaveDistinctMarksAndPaneOwners() throws {
        let chart = Plot(series: [
            .init("A:0", points: [.init(1, 1), .init(1, 2)]),
            .init("A:0", points: [.init(1, 3), .init(1, 4)]),
        ])
        let marks = try #require(frame(chart).chartRegions?.first?.marks)
        #expect(Set(marks.map(\.id)).count == marks.count)
        let body = String(decoding: try JSONEncoder().encode(chart), as: UTF8.self),
            node = ResourceNode(id: "same", title: "Same", content: .note(body: body))
        var two = DisplayList(width: 1000, height: 500)
        for (id, left) in [("left", 0.0), ("right", 500)] {
            RendererRegistry().draw(
                node, snapshot: .init(nodes: [node]), in: Rect(left, 0, 500, 500), scroll: 0,
                view: .chart, owner: PaneControlTarget(id, "same").encoded, into: &two)
        }
        #expect(Set(two.chartRegions!.map(\.id)).count == 2)
        var motion = UIChartMotion()
        motion.apply(to: &two, at: 0)
        #expect(motion.trackedCount == 2)
    }
    @Test func rapidDisjointUpdatesKeepExitHistoryBounded() {
        var motion = UIChartMotion()
        for index in 0..<700 {
            let chart = Plot(series: [
                .init("Series \(index)", style: .scatter, points: [.init(0, 1)])
            ])
            var next = frame(chart)
            motion.apply(to: &next, at: Double(index) / 1000)
            #expect(next.commands.count < 600)
        }
        #expect(motion.trackedCount == 1)
        motion.reset()
        #expect(!motion.isAnimating && motion.trackedCount == 0)
    }
}
