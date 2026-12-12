import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Model comparison source gallery") struct ModelComparisonGalleryTests {
    private func prepare(
        _ s: inout UILibraryModelComparisonState, width: Double = 1024, at time: Double = 0,
        reduced: Bool = false, available: Bool = true
    ) {
        let viewport = Rect(0, 0, width, 1600)
        _ = s.measure(width: width - 40, viewportWidth: width)
        s.prepare(
            in: Rect(20, 0, width - 40, s.height), viewport: viewport, at: time,
            available: available, reducedMotion: reduced)
    }
    @Test func exactFixtureAutomaticallyRunsThreeModelsAtAuthoredSpeeds() {
        var s = UILibraryModelComparisonState()
        prepare(&s)
        #expect(s.model.models == UIModelComparisonFixtures.models)
        #expect(s.model.prompt == UIModelComparisonFixtures.prompt)
        #expect(s.model.generation == 1)
        prepare(&s, at: 0.21)
        #expect(s.model.streams[0].phase == .streaming)
        #expect(s.model.streams[1].phase == .thinking)
        prepare(&s, at: 20)
        #expect(s.model.streams.allSatisfy { $0.phase == .done })
    }
    @Test func voteAdapterWaitsExactlyThreeHundredMillisecondsBeforeSuccessToast() {
        var s = UILibraryModelComparisonState()
        prepare(&s)
        let selected = s.activate("ai.comparison.vote.2", at: 0.1)
        #expect(selected)
        #expect(s.model.winner == 2)
        #expect(s.model.pendingVote != nil)
        #expect(s.takeEffects().isEmpty)
        prepare(&s, at: 0.399)
        #expect(s.takeEffects().isEmpty)
        prepare(&s, at: 0.4)
        #expect(s.model.pendingVote == nil)
        #expect(
            s.takeEffects().contains(
                .toast(
                    .init(
                        title: "Vote recorded", description: "Deep wins this round", success: true))
            ))
    }
    @Test func rapidVotesReplaceScheduledAcknowledgementAndReplayPreservesLatestVote() {
        var s = UILibraryModelComparisonState()
        prepare(&s)
        let a = s.activate("ai.comparison.vote.0", at: 0.1)
        #expect(a)
        let b = s.activate("ai.comparison.vote.1", at: 0.2)
        #expect(b)
        let run = s.activate("ai.comparison.run", at: 0.3)
        #expect(run)
        #expect(s.model.winner == nil)
        prepare(&s, at: 0.401)
        #expect(s.takeEffects().isEmpty)
        prepare(&s, at: 0.5)
        #expect(
            s.takeEffects().contains(
                .toast(
                    .init(
                        title: "Vote recorded", description: "Balanced wins this round",
                        success: true))))
    }
    @Test func unmountCancelsLocalVoteAndDiscardsFocusEffects() {
        var s = UILibraryModelComparisonState()
        prepare(&s)
        let a = s.activate("ai.comparison.vote.0", at: 0.1)
        #expect(a)
        let focus = s.prepareFocus(id: "ai.comparison.run", at: 0.1)
        #expect(focus)
        s.unmount(at: 0.2)
        prepare(&s, at: 1)
        #expect(s.takeEffects().isEmpty)
        #expect(s.nextDeadline == nil)
        #expect(s.model.pendingVote == nil)
    }
    @Test func nativeFocusRequiresAcknowledgementAndEditingKeysRemainReserved() {
        var s = UILibraryModelComparisonState()
        prepare(&s)
        let request = s.prepareFocus(id: "ai.comparison.vote.0", at: 0)
        #expect(request)
        #expect(s.model.focusedID == nil)
        #expect(s.takeEffects().contains(.focus(id: "ai.comparison.vote.0")))
        s.focus("ai.comparison.vote.0", at: 0)
        #expect(s.model.focusedID == "ai.comparison.vote.0")
        let edit = s.key("Enter", focused: "ai.comparison.vote.0", at: 0, isEditing: true)
        #expect(!edit)
        let choose = s.key("Enter", focused: "ai.comparison.vote.0", at: 0)
        #expect(choose)
    }
    @Test func layoutReservesAnswersAndDrawsFiniteCommandsAtBothBreakpoints() throws {
        for width in [390.0, 1280] {
            var s = UILibraryModelComparisonState()
            prepare(&s, width: width)
            let height = s.height, bounds = Rect(20, 0, width - 40, s.height)
            var list = DisplayList(width: width, height: 1600)
            s.draw(in: bounds, into: &list)
            #expect(UIDrawingLayer.inspect(list.commands) != nil)
            _ = try JSONEncoder().encode(list)
            #expect(s.navigationCandidates(hits: list.hits).count == 4)
            #expect(s.layout?.stacked == (width < 768))
            prepare(&s, width: width, at: 20)
            #expect(s.height == height)
        }
    }
    @Test func wrapperCopiesKeepPlaybackAndLocalVotesIndependent() {
        var original = UILibraryModelComparisonState()
        prepare(&original)
        var copy = original
        let selected = copy.activate("ai.comparison.vote.0", at: 0.1)
        #expect(selected)
        #expect(original.model.winner == nil)
        prepare(&copy, at: 0.4)
        #expect(
            copy.takeEffects().contains(
                .toast(
                    .init(
                        title: "Vote recorded", description: "Fast wins this round", success: true))
            ))
        #expect(original.model.pendingVote == nil)
    }
    @Test func unavailableComparisonDoesNotStealFocusButFinishesLocalPlayback() {
        var s = UILibraryModelComparisonState()
        prepare(&s)
        let request = s.prepareFocus(id: "ai.comparison.run", at: 0)
        #expect(request)
        prepare(&s, at: 20, available: false)
        #expect(s.takeEffects().isEmpty)
        #expect(s.model.streams.allSatisfy { $0.phase == .done })
        #expect(!s.isAnimating)
        #expect(s.nextDeadline == nil)
    }
}
