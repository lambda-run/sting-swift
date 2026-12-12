import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct VoiceInputGalleryTests {
    @Test func suppliedTranscriptAndAccessibleToggle() throws {
        var state = UILibraryVoiceInputState()
        _ = state.measure(width: 340, viewportWidth: 900)
        let body = Rect(20, 0, 340, state.height)
        state.prepare(in: body, viewport: Rect(0, 0, 900, 900), at: 0)
        var list = DisplayList(width: 900, height: 900)
        state.draw(in: body, into: &list)
        #expect(
            state.fields.isEmpty
                && list.hits.contains {
                    $0.value == "ai.voice.toggle" && $0.accessibility.label == "Start listening"
                })
        let began = state.activate("ai.voice.toggle", at: 0.1)
        #expect(began)
        state.prepare(in: body, viewport: Rect(0, 0, 900, 900), at: 0.9)
        #expect(state.model.heard == "Move the")
        let stopped = state.key("Enter", focused: "ai.voice.toggle", at: 1)
        #expect(stopped && state.model.final == "Move the meeting to three")
        let results = state.takeEffects()
        #expect(results.contains(.result("Move the meeting to three")))
        state.prepare(in: body, viewport: Rect(0, 0, 900, 900), at: 1.4)
        #expect(!state.isAnimating && state.nextDeadline == nil)
        let encoded = try JSONEncoder().encode(list)
        #expect(!encoded.isEmpty)
    }
    @Test func offscreenAndFocusAcknowledgement() {
        var state = UILibraryVoiceInputState()
        _ = state.measure(width: 320, viewportWidth: 900)
        let body = Rect(0, 0, 320, state.height)
        state.prepare(in: body, viewport: Rect(0, 0, 900, 900), at: 0)
        state.focus("ai.voice.toggle", at: 0.1)
        let focusEffects = state.takeEffects()
        #expect(focusEffects.isEmpty)
        _ = state.activate("ai.voice.toggle", at: 0.2)
        state.prepare(in: body, viewport: Rect(0, 800, 900, 900), at: 0.3)
        #expect(!state.isAnimating)
        state.unmount(at: 0.4)
        let accepted = state.activate("ai.voice.toggle", at: 1)
        #expect(!accepted && state.nextDeadline == nil)
    }
}
