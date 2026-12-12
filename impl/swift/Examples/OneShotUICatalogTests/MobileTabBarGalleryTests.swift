import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct MobileTabBarGalleryTests {
    let body = Rect(20, 30, 294, 600), viewport = Rect(0, 0, 800, 900)
    func phone() -> UILibraryMobileTabBarState {
        var state = UILibraryMobileTabBarState()
        _ = state.measure(width: body.width, viewportWidth: viewport.width, at: 0)
        state.prepare(in: body, viewport: viewport, at: 0)
        return state
    }
    @Test func authoredPhoneUsesExactFrameAndSourceRows() {
        let state = phone(), frame = state.phoneBounds(in: body),
            screen = state.screenBounds(in: body), bar = state.barBounds(in: body)
        #expect(
            frame.width == 250 && frame.height == 440 && screen.width == 234 && screen.height == 424
        )
        #expect(
            screen.x - frame.x == 8 && screen.y - frame.y == 8 && bar.height == 64
                && bar.y + bar.height == screen.y + screen.height)
        #expect(UILibraryMobileTabBarState.caption == "Sliding indicator, centre action, badge")
        #expect(UILibraryMobileTabBarState.pages["home"]?.title == "Good morning")
        #expect(
            UILibraryMobileTabBarState.pages["home"]?.rows.map(\.title) == [
                "Daily summary", "Team standup", "Pricing v2", "Weekly report",
            ])
        #expect(
            UILibraryMobileTabBarState.pages["inbox"]?.rows.map(\.detail) == [
                "Can you review the deck?", "Shipped the auth fix", "Lunch on Friday?",
            ])
        #expect(UILibraryMobileTabBarState.pages["profile"]?.title == "Alex Lee")
        var list = DisplayList(width: 800, height: 900)
        state.draw(in: body, into: &list)
        #expect(
            list.commands.contains {
                if case .rounded(let r, let radius, _) = $0 {
                    return r.width == 72 && r.height == 18 && radius == 9
                }
                return false
            })
        #expect(
            list.hits.filter(\.acceptsInput).count == 5
                && list.hits.allSatisfy { frame.contains($0.rect) })
        #expect(!list.hits.contains { $0.accessibility.role == .tab })
    }
    @Test func inboxSelectionClearsBadgeWithoutMutatingOtherContentOrEmittingToast() {
        var state = phone()
        let target = state.model.tabID("inbox", id: UILibraryMobileTabBarState.id)
        let handled = state.activate(target, at: 1)
        #expect(
            handled && state.selected == "inbox" && state.inbox == 0 && state.model.value == "inbox"
        )
        #expect(
            state.model.items.first { $0.value == "inbox" }?.count == 0
                && state.model.badge(for: "inbox")?.count == 3)
        let effects = state.takeEffects()
        #expect(effects.isEmpty)
        state.prepare(in: body, viewport: viewport, at: 1.21)
        #expect(state.model.badge(for: "inbox") == nil)
        _ = state.activate(state.model.tabID("home", id: UILibraryMobileTabBarState.id), at: 2)
        _ = state.activate(target, at: 3)
        #expect(state.inbox == 0 && state.model.items.count == 4)
    }
    @Test func centerActionEmitsOnlyAuthoredInformationalToast() {
        var state = phone()
        let fired = state.activate(state.model.actionID(id: UILibraryMobileTabBarState.id), at: 1)
        let effects = state.takeEffects()
        #expect(
            fired && state.selected == "home" && state.inbox == 3
                && effects == [.toast(title: "New post", description: "Composer would open here")])
        let drained = state.takeEffects()
        #expect(drained.isEmpty)
    }
    @Test func directionalPaneMotionIsSampledAndMidflightReentryHasContinuousPosition() {
        var state = phone()
        let search = state.model.tabID("search", id: UILibraryMobileTabBarState.id),
            home = state.model.tabID("home", id: UILibraryMobileTabBarState.id)
        _ = state.activate(search, at: 1)
        #expect(state.paneOffset == 24 && state.paneOpacity == 0)
        state.prepare(in: body, viewport: viewport, at: 1.07)
        #expect(state.paneOffset != 24 && state.paneOpacity > 0 && state.isAnimating)
        _ = state.activate(home, at: 1.07)
        #expect(state.paneOffset < 0 && state.paneOpacity > 0)
        state.prepare(in: body, viewport: viewport, at: 1.5)
        #expect(state.paneOffset == 0 && state.paneOpacity == 1 && !state.isAnimating)
        _ = state.activate(search, at: 2)
        state.prepare(in: body, viewport: viewport, at: 2.1, reducedMotion: true)
        #expect(
            state.paneOffset == 0 && state.paneOpacity == 1 && !state.isAnimating
                && state.nextDeadline == nil)
    }
    @Test func keyboardAndFocusAreSeparateAndArrowsRemainOrdinaryHostKeys() {
        var state = phone()
        let search = state.model.tabID("search", id: UILibraryMobileTabBarState.id)
        let arrow = state.key("ArrowRight", focused: search, at: 1),
            composing = state.key("Enter", focused: search, at: 1, isComposing: true)
        #expect(!arrow && !composing && state.selected == "home")
        let enter = state.key("Enter", focused: search, at: 1)
        #expect(enter && state.selected == "search" && state.model.focusedTarget == nil)
        state.focus(search, at: 1)
        #expect(state.model.focusedTarget == search)
        #expect(
            state.focusOrder.count == 5
                && state.focusOrder[2] == state.model.actionID(id: UILibraryMobileTabBarState.id))
    }
    @Test func hiddenUnavailableAndUnmountedOwnersProduceNoHitRegions() {
        var state = phone()
        _ = state.activate(state.model.tabID("inbox", id: UILibraryMobileTabBarState.id), at: 1)
        state.prepare(in: body, viewport: Rect(1000, 1000, 200, 100), at: 1.01)
        var hidden = DisplayList(width: 800, height: 900)
        state.draw(in: body, into: &hidden)
        #expect(hidden.hits.isEmpty && !state.isAnimating)
        state.prepare(in: body, viewport: viewport, at: 2, available: false)
        let unavailable = state.activate(
            state.model.actionID(id: UILibraryMobileTabBarState.id), at: 2)
        #expect(!unavailable)
        var unavailableList = DisplayList(width: 800, height: 900)
        state.draw(in: body, into: &unavailableList)
        #expect(unavailableList.commands.isEmpty && unavailableList.hits.isEmpty)
        state.prepare(in: body, viewport: viewport, at: 3)
        _ = state.activate(state.model.actionID(id: UILibraryMobileTabBarState.id), at: 3)
        state.unmount(at: 3)
        let stale = state.activate(state.model.actionID(id: UILibraryMobileTabBarState.id), at: 4),
            effects = state.takeEffects()
        #expect(!stale && effects.isEmpty && !state.isAnimating)
    }
    @Test func measurementAndContentRemainStableAcrossScrollAndRejectInvalidClock() {
        var state = phone()
        let revision = state.layoutRevision, modelRevision = state.model.layoutRevision,
            height = state.height
        for i in 1...80 {
            let moved = Rect(body.x, body.y - Double(i), body.width, body.height)
            state.prepare(in: moved, viewport: viewport, at: Double(i))
        }
        #expect(
            state.layoutRevision == revision && state.model.layoutRevision == modelRevision
                && state.height == height && state.selected == "home")
        let
            nan = state.activate(
                state.model.tabID("inbox", id: UILibraryMobileTabBarState.id), at: .nan),
            stale = state.activate(
                state.model.tabID("inbox", id: UILibraryMobileTabBarState.id), at: 1)
        #expect(!nan && !stale && state.inbox == 3 && state.selected == "home")
        for width in [234.0, 294.0, 444.0] {
            _ = state.measure(width: width, viewportWidth: width + 40, at: 81)
            #expect(state.phoneBounds(in: Rect(0, 0, width, 600)).width == min(250, width))
        }
    }
}
