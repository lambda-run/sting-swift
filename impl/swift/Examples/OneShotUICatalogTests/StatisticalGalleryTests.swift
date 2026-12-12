import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct StatisticalGalleryTests {
    @Test func showcaseFixturesFollowTheSharedReferenceGeneratorOrder() {
        let fixture = UILibraryStatisticalExamples.initial
        #expect(fixture.errors.map { $0.values.count } == [18, 24, 19, 34])
        #expect(abs((UIStatistics.mean(fixture.errors[0].values) ?? 0) - 41.42280723787964) < 1e-10)
        #expect(fixture.boxes.map { $0.values.count } == [82, 82, 82, 82])
        #expect(abs(fixture.boxes[0].values[0] - 28.965779675712874) < 1e-10)
        #expect(fixture.density.count == 400)
        #expect(abs(fixture.density[0] - 35.78300710567674) < 1e-10)
        #expect(abs((UIStatistics.mean(fixture.density) ?? 0) - 54.342468627991344) < 1e-10)
        var a = fixture, b = fixture
        a.resampleDensity()
        b.resampleDensity()
        #expect(a.density == b.density && a.density != fixture.density)
        #expect(a.errors[0].values == fixture.errors[0].values)
    }
    @Test func interruptedBinChangesStartFromTheVisibleSnapshotAndReduceMotionSettles() {
        var state = UILibraryStatisticsState.initial
        state.changeDensity(bins: 6, at: 10, seen: nil, reduced: false)
        let visible = state.densityFrame(at: 10.2, seen: nil, reduced: false)
        #expect(visible.binCount > 6 && visible.binCount < 18)
        state.changeDensity(bins: 40, at: 10.2, seen: nil, reduced: false)
        let resumed = state.densityFrame(at: 10.2, seen: nil, reduced: false)
        #expect(abs(resumed.binCount - visible.binCount) < 1e-10)
        #expect(resumed.densities == visible.densities && resumed.kde == visible.kde)
        let final = state.densityFrame(at: 10.2, seen: nil, reduced: true)
        #expect(final.binCount == 40 && final.targetBins == 40)
        #expect(final.sampleCount == 400 && final.targetMean == state.density.targetMean)
    }
    @Test func regressionAndForestMatchTheOriginalSharedSourceSamples() throws {
        let state = UILibraryStatisticsState.initial, fixture = state.examples,
            fit = try #require(state.regression.fit), pooled = try #require(state.forest.pooled)
        #expect(fixture.regression.count == 46 && fixture.forest.count == 6)
        #expect(abs(fixture.regression[0].x - 20.601678171475267) < 1e-10)
        #expect(abs(fixture.regression[0].y - 45.323172590327026) < 1e-10)
        #expect(abs(fit.slope - 1.4396892839972844) < 1e-10)
        #expect(abs(fit.intercept - 14.549536363722776) < 1e-10)
        #expect(abs(fixture.forest[0].effect - 0.04304029152741397) < 1e-10)
        #expect(abs(pooled.effect - 0.04552882808411309) < 1e-10)
    }
}
