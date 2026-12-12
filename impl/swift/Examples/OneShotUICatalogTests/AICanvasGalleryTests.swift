import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("AI canvas source gallery") struct AICanvasGalleryTests {
    private func prepare(
        _ state: inout UILibraryAICanvasState, width: Double = 1024, at time: Double = 0,
        reduced: Bool = true, available: Bool = true
    ) {
        let viewport = Rect(0, 0, width, 1400)
        _ = state.measure(width: width - 40, viewportWidth: width)
        state.prepare(
            in: Rect(20, 0, width - 40, state.height), viewport: viewport, at: time,
            available: available, reducedMotion: reduced)
    }
    @Test func sourceProviderWaitsSevenHundredMillisecondsAndCommitsWholeTarget() {
        var state = UILibraryAICanvasState()
        prepare(&state)
        let acceptedAction1 = state.activate("ai.canvas.suggestion", at: 0.1)
        #expect(acceptedAction1)
        #expect(state.model.busy)
        #expect(state.model.versions.count == 1)
        prepare(&state, at: 0.799)
        #expect(state.model.versions.count == 1)
        prepare(&state, at: 0.801)
        #expect(state.model.versions.last == UIAICanvasFixtures.scripts[0].code)
        #expect(!state.model.busy)
        #expect(state.model.nextSuggestion == UIAICanvasFixtures.scripts[1].prompt)
    }
    @Test func scriptedLineExplanationAlsoWaitsInsteadOfBypassingProvider() {
        var state = UILibraryAICanvasState()
        prepare(&state)
        state.updateField("ai.canvas.input", text: "explain line 3", at: 0.1)
        let acceptedAction2 = state.commitField("ai.canvas.input", at: 0.1)
        #expect(acceptedAction2)
        prepare(&state, at: 0.6)
        #expect(state.model.messages.last?.dots == true)
        prepare(&state, at: 0.81)
        #expect(
            state.model.messages.last?.text
                == UIAICanvasFixtures.explain(
                    line: 3, text: UIAICanvasFixtures.initial.components(separatedBy: "\n")[2]))
        #expect(state.model.versions.count == 1)
    }
    @Test func unmountCancelsScheduledProviderAndNativeFields() {
        var state = UILibraryAICanvasState()
        prepare(&state)
        let acceptedAction3 = state.activate("ai.canvas.suggestion", at: 0.1)
        #expect(acceptedAction3)
        state.unmount(at: 0.2)
        prepare(&state, at: 1)
        #expect(state.model.versions.count == 1)
        #expect(state.fields.isEmpty)
        #expect(state.nextDeadline == nil)
    }
    @Test func bothWidthsProduceFiniteBalancedNativeCommandsAndCorrectHeight() throws {
        for width in [390.0, 1280] {
            var state = UILibraryAICanvasState()
            prepare(&state, width: width)
            var list = DisplayList(width: width, height: 1400)
            state.draw(in: Rect(20, 0, width - 40, state.height), into: &list)
            #expect(state.height >= (width < 768 ? 780 : 480))
            #expect(UIDrawingLayer.inspect(list.commands) != nil)
            _ = try JSONEncoder().encode(list)
            let candidates = state.navigationCandidates(hits: list.hits)
            #expect(candidates.filter { $0.value.hasPrefix("ai.canvas.line.") }.count <= 1)
        }
    }
    @Test func wrapperDropsAlreadyCollectedFocusAndCopyOnDisposal() {
        var focused = UILibraryAICanvasState()
        prepare(&focused)
        let acceptedAction4 = focused.activate("ai.canvas.line.0", at: 0.1)
        #expect(acceptedAction4)
        let acceptedAction5 = focused.activate("ai.canvas.askLine", at: 0.1)
        #expect(acceptedAction5)
        focused.unmount(at: 0.2)
        #expect(focused.takeEffects().isEmpty)
        var copied = UILibraryAICanvasState()
        prepare(&copied)
        let acceptedAction6 = copied.activate("ai.canvas.copy", at: 0.1)
        #expect(acceptedAction6)
        copied.unmount(at: 0.2)
        #expect(copied.takeEffects().isEmpty)
        var pending = UILibraryAICanvasState()
        prepare(&pending)
        let acceptedAction7 = pending.activate("ai.canvas.suggestion", at: 0.1)
        #expect(acceptedAction7)
        pending.unmount(at: 0.2)
        prepare(&pending, at: 1)
        #expect(pending.model.pending == nil)
        #expect(pending.nextDeadline == nil)
        #expect(pending.takeEffects().isEmpty)
        #expect(pending.model.versions.count == 1)
    }
    @Test func wrapperDropsCollectedFocusWhenUnavailableBeforeDrain() {
        var state = UILibraryAICanvasState()
        prepare(&state)
        let acceptedAction8 = state.activate("ai.canvas.line.0", at: 0.1)
        #expect(acceptedAction8)
        let acceptedAction9 = state.activate("ai.canvas.askLine", at: 0.1)
        #expect(acceptedAction9)
        prepare(&state, at: 0.2, available: false)
        #expect(state.takeEffects().isEmpty)
        #expect(state.fields.isEmpty)
    }
}
