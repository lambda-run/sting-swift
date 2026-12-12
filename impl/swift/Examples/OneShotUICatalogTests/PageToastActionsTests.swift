import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct PageToastActionsTests {
    @Test func actionsEmitExactlyOnceAndRemainIndependentAcrossToasts() {
        var state = UILibraryPageToastsState(idPrefix: "data.toast")
        let viewport = Rect(0, 0, 390, 900)
        state.advance(
            at: 0, available: true, reducedMotion: true, viewport: viewport, paused: false)
        state.enqueue(
            title: "Deleted one row", description: "", action: .init("large.undo.1", label: "Undo"),
            at: 0)
        state.enqueue(
            title: "Deleted another row", description: "",
            action: .init("large.undo.2", label: "Undo"), at: 0)
        state.advance(
            at: 1, available: true, reducedMotion: true, viewport: viewport, paused: false)
        var list = DisplayList(width: 390, height: 900)
        state.draw(into: &list)
        #expect(
            list.hits.contains {
                $0.value == "data.toast.action.1" && $0.accessibility.label == "Undo"
            })
        let first = state.activate("data.toast.action.1", at: 1)
        let again = state.activate("data.toast.action.1", at: 1)
        let second = state.activate("data.toast.action.2", at: 1)
        #expect(first && second && !again)
        let actions = state.takeActions()
        #expect(actions == ["large.undo.1", "large.undo.2"])
        let drained = state.takeActions()
        #expect(drained.isEmpty)
    }
    @Test func expirationCloseAndQueueTrimmingNeverEmitActions() {
        var state = UILibraryPageToastsState(idPrefix: "data.toast")
        let viewport = Rect(0, 0, 1280, 900)
        state.advance(
            at: 0, available: true, reducedMotion: true, viewport: viewport, paused: false)
        for index in 1...51 {
            state.enqueue(
                title: "Deleted", description: "", action: .init("undo.\(index)", label: "Undo"),
                at: 0)
        }
        #expect(state.count == 50)
        let trimmed = state.activate("data.toast.action.1", at: 1)
        #expect(!trimmed)
        let closed = state.activate("data.toast.close.51", at: 1)
        #expect(closed)
        let closedAction = state.activate("data.toast.action.51", at: 1)
        #expect(!closedAction)
        state.advance(
            at: 6, available: true, reducedMotion: true, viewport: viewport, paused: false)
        let expired = state.activate("data.toast.action.50", at: 6)
        #expect(!expired)
        let actions = state.takeActions()
        #expect(actions.isEmpty)
        state.clear()
        #expect(state.count == 0)
    }
}
