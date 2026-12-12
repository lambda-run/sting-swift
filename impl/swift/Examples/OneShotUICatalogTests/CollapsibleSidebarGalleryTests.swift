import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct CollapsibleSidebarGalleryTests {
    private func prepare(
        _ state: inout UILibraryCollapsibleSidebarState, width: Double = 940, at time: Double = 0,
        reduced: Bool = true, coarse: Bool = false
    ) -> Rect {
        _ = state.measure(width: width, viewportWidth: 1000, at: time, coarse: coarse)
        let body = Rect(20, 0, width, state.height)
        state.prepare(
            in: body, viewport: Rect(0, 0, 1000, 900), at: time, reducedMotion: reduced,
            coarse: coarse)
        return body
    }
    @Test func sourceFixtureAndFourCardPageRemainExactAndStable() throws {
        var state = UILibraryCollapsibleSidebarState()
        let body = prepare(&state)
        #expect(
            state.model.items.map(\.label) == [
                "Home", "Inbox", "Projects", "Analytics", "Team", "Settings",
            ])
        #expect(
            state.model.title == "Northwind" && state.model.user?.name == "Alex Lee"
                && state.model.user?.detail == "Pro plan")
        #expect(
            state.contentBounds.height == 400 && state.height > 450
                && state.model.layout?.sidebar.width == 220)
        var a = DisplayList(width: 1000, height: 900), b = a
        state.draw(in: body, into: &a)
        state.draw(in: body, into: &b)
        #expect(try canonicalTestJSON(a) == canonicalTestJSON(b))
        let content = try #require(state.model.panel?.bounds)
        let placeholders = a.commands.compactMap { command -> Rect? in
            if case .rounded(let r, _, _) = command, r.x >= content.x, r.y >= content.y + 30 {
                return r
            }
            return nil
        }
        #expect(
            placeholders.filter { $0.height == 70 }.count == 3
                && placeholders.filter { $0.height == content.height - 118 }.count == 1)
    }
    @Test func fixtureUsesNativeFocusAcknowledgementAndPortalTooltipPass() {
        var state = UILibraryCollapsibleSidebarState()
        let body = prepare(&state, width: 330)
        #expect(state.model.collapsed && state.model.layout?.main.width == 270)
        let changed = state.activate("nav.sidebar.item.inbox", at: 1)
        #expect(changed && state.model.value == "inbox" && state.focusedID == nil)
        let effects = state.takeEffects()
        #expect(effects.contains(.focus("nav.sidebar.item.inbox")))
        state.focus("nav.sidebar.item.inbox", at: 1)
        #expect(state.focusedID == "nav.sidebar.item.inbox")
        // Focus already armed this same owner's tooltip. Pointer entry must
        // preserve it rather than invent a second delay after it is visible.
        _ = prepare(&state, width: 330, at: 1.25)
        _ = prepare(&state, width: 330, at: 1.5)
        state.hoverHit("nav.sidebar.item.inbox", at: 2)
        #expect(
            state.model.tooltip?.text == "Inbox" && state.model.tooltip?.opacity == 1
                && state.nextDeadline == nil)
        _ = prepare(&state, width: 330, at: 2.08)
        var list = DisplayList(width: 1000, height: 900)
        state.draw(in: body, into: &list)
        let before = list.commands.count
        state.drawOverlays(into: &list)
        #expect(list.commands.count == before + 2)
        let open = state.key("[", at: 3)
        #expect(open && !state.model.collapsed && state.model.layout?.overlay == true)
        let outside = state.activate("nav.sidebar.outside", at: 4)
        #expect(outside && state.model.collapsed)
        state.unmount(at: 5)
        let dead = state.key("[", at: 6)
        #expect(!dead && state.nextDeadline == nil)
    }
}
