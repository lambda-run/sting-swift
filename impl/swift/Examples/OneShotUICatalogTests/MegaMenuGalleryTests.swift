import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct MegaMenuGalleryTests {
    @Test func galleryDeliberatelyOpensOnceAtSixtyPercentAndThenAllowsOtherPanels() {
        var state = UILibraryMegaMenuState()
        let body = Rect(20, 0, 900, 600), height = state.measure(width: 900, viewportWidth: 940)
        #expect(height >= 516)
        state.prepare(in: body, viewport: Rect(0, 0, 940, 300), at: 0, reducedMotion: true)
        #expect(!state.seen && state.model.current == nil)
        state.prepare(in: body, viewport: Rect(0, 0, 940, 600), at: 1, reducedMotion: true)
        #expect(state.seen && state.model.current == 0 && !state.model.isControlled)
        let acceptedAction1 = state.activate("navigation.mega.top.1", at: 2)
        #expect(acceptedAction1)
        #expect(state.model.current == 1)
        state.outside(at: 3)
        state.prepare(in: body, viewport: Rect(0, 0, 940, 600), at: 4, reducedMotion: true)
        #expect(state.model.current == nil)
    }
    @Test func captionAndHostProduceAdaptiveWholeCardHeightAndNativeDrawCommands() {
        var state = UILibraryMegaMenuState()
        let wide = state.measure(width: 1100, viewportWidth: 1280),
            narrow = state.measure(width: 310, viewportWidth: 390)
        #expect(narrow >= wide)
        let body = Rect(20, 0, 310, narrow)
        state.prepare(in: body, viewport: Rect(0, 0, 390, 1000), at: 0, reducedMotion: true)
        #expect(abs(state.host.y + 420 + 20 - narrow) < 0.0001)
        var list = DisplayList(width: 390, height: 1000)
        state.draw(in: body, into: &list)
        #expect(list.hits.contains { $0.value == "navigation.mega.top.0" })
        #expect(UIDrawingLayer.inspect(list.commands) != nil)
    }
    @Test func effectsRemainTypedAndUnmountCancelsPendingTimersAndFocusIntents() {
        var state = UILibraryMegaMenuState()
        _ = state.measure(width: 900, viewportWidth: 940)
        state.prepare(
            in: Rect(20, 0, 900, 700), viewport: Rect(0, 0, 940, 1000), at: 0, reducedMotion: true)
        _ = state.takeEffects()
        let acceptedAction2 = state.activate("navigation.mega.top.3", at: 1)
        #expect(acceptedAction2)
        #expect(
            state.takeEffects().contains {
                if case .link(.route("#pages")) = $0 { return true }
                return false
            })
        state.hover(nil, x: 0, y: 0, at: 2)
        #expect(state.nextDeadline != nil)
        state.unmount(at: 3)
        #expect(state.nextDeadline == nil && state.takeEffects().isEmpty)
        let acceptedAction3 = state.activate("navigation.mega.top.0", at: 4)
        #expect(!acceptedAction3)
    }
}
