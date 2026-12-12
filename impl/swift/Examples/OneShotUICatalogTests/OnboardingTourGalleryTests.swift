import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct OnboardingTourGalleryTests {
    func prepared(_ width: Double = 390) -> (UILibraryOnboardingTourState, Rect) {
        var state = UILibraryOnboardingTourState()
        let height = state.measure(width: width, viewportWidth: width + 40),
            body = Rect(20, 90, width, height)
        state.prepare(in: body, viewport: Rect(0, 72, width + 40, 1000), at: 1)
        return (state, body)
    }
    @Test func exactFixtureAndIntrinsicSizingHaveNoSyntheticClock() {
        var state = UILibraryOnboardingTourState()
        let height = state.measure(width: 390, viewportWidth: 1280)
        #expect(
            height > 0 && state.lastTime == 0 && state.model.lastTime == 0 && !state.model.visible
                && !state.isAnimating && state.nextDeadline == nil)
        #expect(state.model.steps.map(\.target) == ["title", "new", "search"])
        #expect(
            state.model.steps.map(\.title) == [
                "Your projects", "Create in one click", "Find anything",
            ])
        #expect(
            state.model.steps[0].body == "Everything you’re working on lives here."
                && state.model.step == -1)
        let revision = state.metricRevision
        for _ in 0..<10 { _ = state.measure(width: 390, viewportWidth: 1280) }
        let observed1 = state.takeEffects()
        #expect(state.metricRevision == revision && observed1.isEmpty)
    }
    @Test func localOwnedRegionIncludesStartRowAndEveryTooltipHitStaysInside() throws {
        for width in [254.0, 294, 390, 700, 1280] {
            var (state, body) = prepared(width)
            let fixture = state.fixture(in: body)
            #expect(
                fixture.region.contains(fixture.start) && fixture.region.contains(fixture.panel))
            let observed2 = state.activate("overlays.tour.start", at: 2)
            #expect(observed2)
            state.prepare(in: body, viewport: Rect(0, 72, width + 40, 1000), at: 2.4)
            let layout = try #require(state.model.layout(in: fixture.region))
            #expect(
                layout.spotlight.x == fixture.title.x - 4
                    && layout.spotlight.width == fixture.title.width + 8)
            var list = DisplayList(width: width + 40, height: 1000)
            state.draw(in: body, into: &list)
            #expect(list.hits.allSatisfy { fixture.region.contains($0.rect) })
            let dialog = try #require(
                list.hits.first {
                    $0.value == "overlays.tour.dialog" && $0.accessibility.only == true
                })
            #expect(dialog.accessibility.modal == false && dialog.accessibility.role == .dialog)
            #expect(
                list.hits.contains { $0.value == "overlays.tour.start" }
                    && !list.hits.contains { $0.value.contains("scrim") })
            let candidates = state.navigationCandidates(hits: list.hits)
            #expect(!candidates.contains { $0.value == "overlays.tour.new" })
        }
    }
    @Test func startAndNextFocusOnlyWhenReadyWithoutNewProjectSideEffects() {
        var (state, body) = prepared()
        let observed3 = state.activate("overlays.tour.new", at: 2)
        let observed4 = state.takeEffects()
        #expect(observed3 && observed4.isEmpty)
        let observed5 = state.activate("overlays.tour.start", at: 2)
        #expect(observed5)
        let observed6 = state.takeEffects()
        #expect(observed6 == [.stepChanged(0)])
        state.prepare(in: body, viewport: Rect(0, 72, 430, 1000), at: 2)
        let observed7 = state.takeEffects()
        #expect(observed7 == [.focusNext])
        let observed8 = state.activate("overlays.tour.next", at: 3)
        #expect(observed8)
        state.prepare(in: body, viewport: Rect(0, 72, 430, 1000), at: 3)
        let observed9 = state.takeEffects()
        #expect(state.model.step == 1 && observed9 == [.stepChanged(1)])
        let observed10 = state.key("ArrowRight", editable: true, at: 4)
        #expect(!observed10 && state.model.step == 1)
        let observed11 = state.key("Escape", editable: true, at: 4)
        #expect(observed11 && state.model.step == -1)
    }
    @Test func scrollingOutKeepsCurrentStepAndQuiescesFiniteAnimations() {
        var (state, body) = prepared()
        _ = state.activate("overlays.tour.start", at: 2)
        state.prepare(in: body, viewport: Rect(0, 72, 430, 1000), at: 2)
        _ = state.takeEffects()
        state.prepare(in: body, viewport: Rect(0, 2000, 430, 500), at: 2.05)
        let observed12 = state.takeEffects()
        #expect(
            state.model.step == 0 && !state.isAnimating && state.nextDeadline == nil
                && observed12.isEmpty)
        let observed13 = state.activate("overlays.tour.next", at: 3)
        #expect(!observed13)
        state.prepare(in: body, viewport: Rect(0, 72, 430, 1000), at: 100)
        let observed14 = state.takeEffects()
        #expect(state.model.step == 0 && !state.isAnimating && observed14.isEmpty)
    }
    @Test func cachedDrawsEmitExactSourceProjectNamesAndMetadataWithoutMutations() {
        var (state, body) = prepared()
        let revision = state.metricRevision, time = state.lastTime
        var strings: [String] = []
        for _ in 0..<3 {
            var list = DisplayList(width: 430, height: 1000)
            state.draw(in: body, into: &list)
            strings = list.commands.compactMap { command in
                switch command {
                case .text(_, let text, _, _, _), .rightText(_, let text, _, _, _),
                    .centerText(_, let text, _, _, _):
                    text
                default: nil
                }
            }
        }
        for text in [
            "Search projects…", "Website redesign", "Mobile app", "Brand refresh", "2 h ago",
            "Yesterday", "3 days ago", "3 steps · about 20 seconds", "Start tour", "New project",
        ] { #expect(strings.contains(text)) }
        let observed15 = state.takeEffects()
        #expect(state.metricRevision == revision && state.lastTime == time && observed15.isEmpty)
    }
}
