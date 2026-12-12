import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct SettingsPageGalleryTests {
    @discardableResult private func prepare(
        _ state: inout UILibrarySettingsPageState, width: Double = 940, at time: Double = 0,
        reduced: Bool = true
    ) -> Rect {
        _ = state.measure(width: width, viewportWidth: 1000, at: time)
        let body = Rect(20, 0, width, state.height)
        state.prepare(in: body, viewport: Rect(0, 0, 1000, 1000), at: time, reducedMotion: reduced)
        return body
    }
    @Test func fixtureNativeFieldsAndFailureRollback() {
        var state = UILibrarySettingsPageState()
        _ = prepare(&state)
        #expect(
            state.fields.map(\.id) == ["pages.settings.row.name", "pages.settings.row.pronouns"])
        #expect(
            state.fields[0].text == "Alex Lee" && state.fields[1].placeholder == "e.g. they/them")
        let changed = state.updateField(
            id: "pages.settings.row.name", text: "", selection: NSRange(location: 0, length: 0),
            at: 0.1)
        #expect(changed && state.model.value("name") == .string(""))
        _ = prepare(&state, at: 0.8)
        #expect(state.model.failure == nil)
        _ = prepare(&state, at: 1.05)
        #expect(
            state.model.value("name") == .string("Alex Lee")
                && state.model.failure?.text.contains("a display name is required") == true)
        #expect(state.fields[0].text == "Alex Lee")
    }
    @Test func offscreenSettingsSkipPlacementAndCompleteSave() {
        var state = UILibrarySettingsPageState()
        let body = prepare(&state)
        let changed = state.updateField(id: "pages.settings.row.name", text: "", at: 0.1)
        #expect(changed)

        let offscreen = Rect(0, body.height + 1, 1000, 100)
        state.prepare(in: body, viewport: offscreen, at: 0.8)
        #expect(state.layout == nil && state.fields.isEmpty && !state.isAnimating)
        state.prepare(in: body, viewport: offscreen, at: 1.05)
        #expect(state.model.value("name") == .string("Alex Lee"))
        #expect(state.model.failure?.text.contains("a display name is required") == true)

        _ = prepare(&state, at: 1.1)
        #expect(state.layout != nil && state.fields.first?.text == "Alex Lee")
    }
    @Test func mobileRovingRevealStyledDropdownAndHostThemeEffect() {
        var state = UILibrarySettingsPageState()
        _ = prepare(&state, width: 330)
        let end = state.key("End", focused: "pages.settings.nav.profile", at: 1)
        #expect(end && state.model.activeIndex == 4 && (state.layout?.scrollOffset ?? 0) > 0)
        let focus = state.takeEffects()
        #expect(focus.contains(.focus("pages.settings.nav.appearance")))
        let opened = state.activate("pages.settings.row.theme", at: 1.1)
        #expect(opened && state.overlayPanels.count == 1)
        var overlays = DisplayList(width: 1000, height: 1000)
        state.drawOverlays(into: &overlays)
        #expect(
            overlays.hits.contains {
                $0.value == "pages.settings.option.2" && $0.accessibility.role == .menuItem
            })
        let selected = state.activate("pages.settings.option.2", at: 1.2)
        #expect(selected && state.overlayPanels.isEmpty)
        #expect(state.model.value("theme") == .string("dark"))
        _ = prepare(&state, width: 330, at: 1.45)
        let effects = state.takeEffects()
        #expect(
            effects.contains(.theme("dark")) && effects.contains(.focus("pages.settings.row.theme"))
        )
    }
    @Test func nativeSelectionFocusAcknowledgementAndUnmount() {
        var state = UILibrarySettingsPageState()
        _ = prepare(&state)
        state.focus("pages.settings.row.name", at: 0.1)
        let ack = state.takeEffects()
        #expect(ack.isEmpty)
        let updated = state.updateField(
            id: "pages.settings.row.name", text: "Alexander",
            selection: NSRange(location: 2, length: 3), at: 0.2)
        #expect(updated && state.fields[0].selection == NSRange(location: 2, length: 3))
        let nav = state.activate("pages.settings.nav.security", at: 0.3)
        #expect(nav && state.fields.isEmpty && state.model.nextDeadline == nil)
        _ = prepare(&state, at: 0.55)
        let action = state.activate("pages.settings.row.passkeys", at: 0.6)
        #expect(action)
        #expect(
            state.takeEffects().contains(
                .action(title: "Add a passkey", description: "Demo only: this would open a dialog"))
        )
        state.unmount(at: 1)
        let dead = state.activate("pages.settings.nav.profile", at: 2)
        #expect(!dead && state.nextDeadline == nil && state.fields.isEmpty)
    }
    @Test func selectionSnapshotsPreserveDebounceAndWheelDoesNotSnapToActive() {
        var state = UILibrarySettingsPageState()
        _ = prepare(&state, width: 330)
        _ = state.updateField(
            id: "pages.settings.row.name", text: "New name",
            selection: NSRange(location: 2, length: 0), at: 0.1)
        let deadline = state.model.nextDeadline
        _ = state.updateField(
            id: "pages.settings.row.name", text: "New name",
            selection: NSRange(location: 3, length: 0), at: 0.4)
        #expect(state.model.nextDeadline == deadline && state.fields[0].selection.location == 3)
        _ = state.key("End", focused: "pages.settings.nav.profile", at: 0.5)
        let nav = state.layout!.nav
        let consumed = state.scrollResult(
            x: nav.x + 20, y: nav.y + 20, deltaX: -80, deltaY: 0, at: 0.6)
        let offset = state.layout!.scrollOffset
        _ = prepare(&state, width: 330, at: 0.7)
        #expect(consumed.handled && state.layout!.scrollOffset == offset)
        let edge = state.scrollResult(
            x: nav.x + 20, y: nav.y + 20, deltaX: 0, deltaY: -10000, at: 0.8)
        #expect(edge.handled && edge.outerV < 0 && state.layout!.scrollOffset == 0)
    }
    @Test func nativeFallbackDrawingUsesSameFieldAndRovingGeometry() throws {
        var state = UILibrarySettingsPageState()
        let body = prepare(&state, width: 330)
        var list = DisplayList(width: 1000, height: 1000)
        state.draw(in: body, nativeInputs: state.nativeInputIDs, into: &list)
        #expect(
            list.hits.contains {
                $0.value == "pages.settings.row.name" && $0.accessibility.hidden == true
            })
        let navigation = state.navigationCandidates(hits: list.hits).filter {
            $0.value.hasPrefix("pages.settings.nav.")
        }
        #expect(navigation.count == 1 && navigation[0].value == "pages.settings.nav.profile")
        let encoded = try JSONEncoder().encode(list)
        #expect(!encoded.isEmpty)
    }
}
