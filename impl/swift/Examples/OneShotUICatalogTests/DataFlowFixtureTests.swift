import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct DataFlowFixtureTests {
    let viewport = Rect(0, 0, 1000, 900)
    @Test func exactSourceFixtureHasFiveSourcesFourTargetsAndLocalDemoSimulation() {
        let state = UILibraryDataFlowState()
        #expect(
            state.model.sources.map(\.label) == [
                "Postgres", "Stripe", "S3 bucket", "Webhooks", "Kafka",
            ])
        #expect(state.model.sources.map(\.rate) == [120, 64, 90, 40, 150])
        #expect(
            state.model.targets.map(\.label) == ["Warehouse", "Dashboards", "Alerts", "Public API"])
        #expect(state.model.targets.map(\.share) == [0.45, 0.3, 0.1, 0.15] && state.model.simulate)
        #expect(
            state.model.engine == "Engine"
                && state.model.stages == ["Ingest", "Transform", "Enrich", "Route"])
    }
    @Test func intrinsicMeasureDoesNotPauseRunningTrafficOrRestartIntervals() {
        var state = UILibraryDataFlowState()
        state.measure(width: 960, viewportWidth: 1000)
        let body = Rect(20, 0, 960, state.height)
        state.prepare(in: body, viewport: viewport, at: 0)
        state.prepare(in: body, viewport: viewport, at: 0.5)
        let deadline = state.nextDeadline, steps = state.model.simulationSteps,
            visible = state.model.visible, clock = state.model.lastTime
        for _ in 0..<50 { state.measure(width: 960, viewportWidth: 1000) }
        #expect(
            state.nextDeadline == deadline && state.model.simulationSteps == steps
                && state.model.visible == visible && state.model.lastTime == clock)
        state.prepare(in: body, viewport: viewport, at: 1)
        #expect(state.model.snapshot.throughput > 0)
    }
    @Test func measuredHeightContainsOwnHeaderGraphControlsStatsAndBottomTwentyAtAllSourceModes() {
        for (width, vw, coarse) in [
            (320.0, 360.0, false), (560.0, 600.0, false), (960.0, 1000.0, false),
            (600.0, 1000.0, true),
        ] {
            var state = UILibraryDataFlowState()
            state.measure(width: width, viewportWidth: vw, coarse: coarse)
            let body = Rect(20, 30, width, state.height), layout = state.layout(in: body)!
            #expect(layout.tall == (width < 560) && body.contains(layout.diagram))
            #expect(
                layout.stats.allSatisfy { body.contains($0) }
                    && layout.stats.last!.y + layout.stats.last!.height + 20 == body.y
                        + state.height
            )
            var list = DisplayList(width: vw, height: 1200)
            state.draw(in: body, into: &list)
            #expect(
                list.hits.filter { $0.value.hasPrefix("diagrams.dataflow.source.") }.count == 5
                    && list.hits.filter { $0.value.hasPrefix("diagrams.dataflow.target.") }.count
                        == 4
            )
            #expect(
                list.hits.first { $0.value == "diagrams.dataflow.speed" }?.slider?.minimum == 0.3
                    && list.hits.first { $0.value == "diagrams.dataflow.speed" }?.slider?.maximum
                        == 3
            )
        }
    }
    @Test func visibilityRequiresFivePercentToRunAndThirtyPercentForOnceOnlyReveal() {
        var state = UILibraryDataFlowState()
        state.measure(width: 960, viewportWidth: 1000)
        let original = Rect(20, 0, 960, state.height), content = state.contentBounds(in: original)!
        func body(_ fraction: Double) -> Rect {
            Rect(20, 900 - content.height * fraction - (content.y - original.y), 960, state.height)
        }
        state.prepare(in: body(0.04), viewport: viewport, at: 0)
        #expect(!state.model.visible && !state.model.hasRevealed && state.nextDeadline == nil)
        state.prepare(in: body(0.1), viewport: viewport, at: 1)
        #expect(state.model.visible && !state.model.hasRevealed && state.nextDeadline == 2)
        state.prepare(in: body(0.31), viewport: viewport, at: 2)
        #expect(state.model.hasRevealed)
        state.prepare(in: body(0.01), viewport: viewport, at: 3)
        #expect(state.model.hasRevealed && !state.isAnimating && state.nextDeadline == nil)
    }
    @Test func pausedAndReducedFixtureRoutesInputsWithoutInventedToolbarOrNetworkEffects() {
        var state = UILibraryDataFlowState()
        state.measure(width: 960, viewportWidth: 1000)
        let body = Rect(20, 0, 960, state.height)
        state.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        state.hover("diagrams.dataflow.source.2", at: 0)
        #expect(state.model.highlight == .source(2))
        let paused = state.activate("diagrams.dataflow.pause", at: 0),
            changed = state.setSpeed(1.5, at: 0)
        state.prepare(in: body, viewport: viewport, at: 2, reducedMotion: true)
        #expect(paused && changed && state.model.paused && state.model.particles.isEmpty)
        #expect(abs(state.model.speed - 1.5) < 1e-9)
        #expect(state.model.stage == 1)
        let escaped = state.key(.escape, from: "diagrams.dataflow.source.2", at: 2)
        #expect(escaped && state.model.highlight == nil)
        state.focus("diagrams.dataflow.target.0", at: 2)
        let value = state.nodeRect("diagrams.dataflow.target.0", in: body)
        #expect(value != nil && state.model.highlight == .target(0))
    }
    @Test func hiddenRepeatedFramesPreserveFixtureAndSdkCacheRevisions() {
        var state = UILibraryDataFlowState()
        state.measure(width: 600, viewportWidth: 1000, coarse: true)
        let body = Rect(20, -3000, 600, state.height)
        state.prepare(in: body, viewport: viewport, at: 0, coarse: true)
        let metrics = state.metricRevision, geometry = state.model.geometryRevision,
            sdkMetrics = state.model.metricRevision
        for i in 1...100 {
            state.measure(width: 600, viewportWidth: 1000, coarse: true)
            state.prepare(in: body, viewport: viewport, at: Double(i), coarse: true)
            var list = DisplayList(width: 1000, height: 900)
            state.draw(in: body, into: &list)
        }
        #expect(
            state.metricRevision == metrics && state.model.geometryRevision == geometry
                && state.model.metricRevision == sdkMetrics && state.model.randomDrawCount == 0)
        #expect(!state.isAnimating && state.nextDeadline == nil)
    }
}
