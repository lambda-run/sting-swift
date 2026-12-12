import Testing
import StingRender
import OneShotUICatalogSupport
import OneShotUI

struct ComparisonGalleryTests {
    @Test func updatesAnimateGeometryWhileSummariesExposeCurrentData() {
        var state = UILibraryState(), motion = ControlMotion()
        motion.beginFrame(at: 0, reducedMotion: false)
        _ = UILibraryPresentation(state: state, at: 0, motion: &motion)
        motion.endFrame()
        state.moreUpdated = Set(UILibrary.comparisonKeys)
        motion.beginFrame(at: 0.01, reducedMotion: false)
        let beginning = UILibraryPresentation(state: state, at: 0.01, motion: &motion)
        motion.endFrame()
        #expect(beginning.comparisonValues["waterfall"]?.first == 40)
        motion.beginFrame(at: 0.1, reducedMotion: false)
        let middle = UILibraryPresentation(state: state, at: 0.1, motion: &motion)
        motion.endFrame()
        #expect((middle.comparisonValues["waterfall"]?.first ?? 0) > 40)
        #expect((middle.comparisonValues["waterfall"]?.first ?? 100) < 42)
        motion.beginFrame(at: 2, reducedMotion: false)
        let final = UILibraryPresentation(state: state, at: 2, motion: &motion)
        motion.endFrame()
        #expect(final.comparisonValues["waterfall"]?.first == 42)
        let height = UILibrary.contentHeight(width: 920),
            list = UILibrary.draw(state: state, width: 920, height: height, presentation: final)
        #expect(
            list.hits.contains {
                $0.value == "more.waterfall" && $0.accessibility.label?.contains("End 78") == true
            })
        #expect(
            list.commands.contains {
                if case .triangle = $0 { return true }
                return false
            })
    }
}
