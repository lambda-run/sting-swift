import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Pure traversal checks: no native fields, application, windows or OS focus.
struct FormPortNavigationTests {
    func hit(_ value: String, role: HitRegion.AccessibilityRole = .button, hidden: Bool = false)
        -> HitRegion
    {
        HitRegion(
            Rect(0, 0, 100, 32), .choose, value,
            accessibility: .init(
                role: role,
                hidden: hidden))
    }
    @Test func asyncSourceOrderKeepsChipRemovalsBeforeNativeInputAndUnrelatedOrder() {
        let state = UILibraryAsyncOptionsState(), emoji = UIEmojiInput()
        let grace = "forms.async.reviewers.remove.grace-hopper",
            dieter = "forms.async.reviewers.remove.dieter-rams"
        let raw = [
            hit("before"), hit("forms.async.city.focus"),
            hit("forms.async.city.input", role: .combobox, hidden: true),
            hit("forms.async.city.fail", role: .checkbox),
            hit("forms.async.product.input", role: .combobox, hidden: true), hit("middle"),
            hit("forms.async.reviewers.input", role: .combobox, hidden: true), hit(dieter),
            hit(grace), hit("forms.async.reviewers.fail", role: .checkbox), hit("after"),
            hit("forms.async.city.option.0", role: .option),
            hit("forms.async.city.list", role: .listbox),
            hit("forms.async.reviewers.value", role: .staticText),
        ]
        let original = raw.map(\.value),
            navigation = UILibrary.formPortNavigation(raw, async: state, emoji: emoji)
        #expect(
            navigation.map(\.value) == [
                "before", "forms.async.city.input", "forms.async.city.fail",
                "forms.async.product.input", "middle", grace, dieter, "forms.async.reviewers.input",
                "forms.async.reviewers.fail", "after",
            ])
        #expect(
            navigation.filter { !$0.value.hasPrefix("forms.async.") }.map(\.value) == [
                "before", "middle", "after",
            ])
        #expect(
            navigation.filter { $0.accessibility.role == .combobox }.allSatisfy {
                $0.accessibility.hidden == true
            })
        #expect(
            raw.map(\.value) == original && raw.contains { $0.accessibility.role == .option },
            "Traversal must leave the raw pointer/AX collection untouched")
    }
    func fail(_ model: inout UIAsyncOptions) throws {
        model.input("Lo", at: 0)
        model.advance(at: 0.2, visible: true, reducedMotion: false)
        let effects = model.takeEffects(),
            request = try #require(
                effects.compactMap { effect -> UIAsyncOptions.Request? in
                    if case .load(let request) = effect { return request }
                    return nil
                }.first)
        let accepted = model.complete(request, result: .failure(.init("Network error")), at: 0.3)
        #expect(accepted)
    }
    @Test func existingErrorRetryMovesFromGlobalOverlayToImmediatelyAfterItsInput() throws {
        var state = UILibraryAsyncOptionsState()
        try fail(&state.city)
        let raw = [
            hit("before"), hit("forms.async.city.input", role: .combobox, hidden: true),
            hit("forms.async.city.fail", role: .checkbox),
            hit("forms.async.product.input", role: .combobox, hidden: true), hit("after"),
            hit("forms.async.city.retry"),
        ]
        let navigation = UILibrary.formPortNavigation(raw, async: state, emoji: UIEmojiInput())
        #expect(
            navigation.map(\.value) == [
                "before", "forms.async.city.input", "forms.async.city.retry",
                "forms.async.city.fail", "forms.async.product.input", "after",
            ])
        let tab = state.city.key(.tab, at: 0.4)
        #expect(
            !tab && !state.city.open,
            "Traversal ordering must not change the source's ordinary Tab-close behavior")
    }
    @Test func missingOrDisabledControlsNeverCreateSyntheticStops() throws {
        var state = UILibraryAsyncOptionsState()
        try fail(&state.city)
        var disabled = hit("forms.async.city.fail", role: .checkbox)
        disabled.accessibility.enabled = false
        let raw = [
            hit("unrelated", hidden: true), hit("forms.async.city.retry"), disabled,
            hit("forms.async.reviewers.remove.dieter-rams"),
            hit("forms.async.reviewers.input", role: .combobox, hidden: true),
        ]
        let navigation = UILibrary.formPortNavigation(raw, async: state, emoji: UIEmojiInput())
        #expect(
            navigation.map(\.value) == [
                "unrelated", "forms.async.city.retry", "forms.async.reviewers.remove.dieter-rams",
                "forms.async.reviewers.input",
            ])
        #expect(
            !navigation.contains {
                $0.value == "forms.async.city.input"
                    || $0.value == "forms.async.reviewers.remove.grace-hopper"
            })
        #expect(
            navigation.first?.accessibility.hidden == true,
            "Unrecognized hidden native anchors reach the host's existing allowlist")
    }
    func emojiHits(query: String) -> (UIEmojiInput, [HitRegion]) {
        var emoji = UIEmojiInput()
        _ = emoji.pick("❤️", at: 0)
        emoji.advance(at: 0, visible: true, reducedMotion: true)
        _ = emoji.setOpen(true, at: 0)
        emoji.updateSearch(query, at: 0)
        emoji.prepare(width: 294)
        let anchor = Rect(20, 40, 294, 36), viewport = Rect(0, 0, 334, 600)
        _ = emoji.preparePopup(anchor: anchor, viewport: viewport)
        emoji.advance(at: 0.2, visible: true, reducedMotion: true)
        var list = DisplayList(width: 334, height: 600)
        list.hits.append(hit("before"))
        emoji.draw(in: Rect(20, 40, 294, emoji.contentHeight), into: &list)
        list.hits.append(hit("after"))
        emoji.drawPopup(anchor: anchor, viewport: viewport, into: &list)
        return (emoji, list.hits)
    }
    @Test func queryKeepsOneCategoryStopBeforeCheckedTabFilteringAndOneGridStop() {
        let (emoji, raw) = emojiHits(query: "yes")
        #expect(
            raw.filter { $0.accessibility.role == .tab }.allSatisfy {
                $0.accessibility.checked == false
            })
        let navigation = UILibrary.formPortNavigation(
            raw, async: UILibraryAsyncOptionsState(), emoji: emoji)
        let hostFiltered = navigation.filter {
            ![HitRegion.AccessibilityRole.radio, .tab].contains($0.accessibility.role ?? .button)
                || $0.accessibility.checked == true
        }
        #expect(
            hostFiltered.filter { $0.keyboardID == "forms.emoji.picker.categories" }.map(\.value)
                == ["forms.emoji.picker.category.0"])
        #expect(hostFiltered.filter { $0.keyboardID == "forms.emoji.picker.grid" }.count == 1)
        #expect(
            hostFiltered.contains {
                $0.value == "forms.emoji.picker.search" && $0.accessibility.hidden == true
            })
        #expect(
            raw.filter { $0.accessibility.role == .tab }.count == 5,
            "AX retains every actual tab and its unchecked query state")
    }
    @Test func recentAndMainCollapseIndependentlyAndPopupFollowsTriggerBeforeReaction() throws {
        let (emoji, raw) = emojiHits(query: "")
        let
            navigation = UILibrary.formPortNavigation(
                raw, async: UILibraryAsyncOptionsState(), emoji: emoji),
            values = navigation.map(\.value)
        #expect(
            navigation.filter { $0.keyboardID == "forms.emoji.picker.recent" }.count == 1
                && navigation.filter { $0.keyboardID == "forms.emoji.picker.grid" }.count == 1)
        let trigger = try #require(values.firstIndex(of: "forms.emoji.trigger")),
            category = try #require(values.firstIndex(of: "forms.emoji.picker.category.0")),
            recent = try #require(values.firstIndex(of: "forms.emoji.picker.recent.0")),
            main = try #require(values.firstIndex(of: "forms.emoji.picker.main.0")),
            reaction = try #require(values.firstIndex(of: "forms.emoji.reaction.2764-fe0f"))
        #expect(category == trigger + 1 && recent < main && main < reaction)
        #expect(
            navigation.filter { $0.value == "before" || $0.value == "after" }.map(\.value) == [
                "before", "after",
            ])
    }
    @Test func wheelScrolledGridTabEntryResolvesAndRevealsItsRememberedCell() throws {
        var emoji = UIEmojiInput()
        _ = emoji.pick("❤️", at: 0)
        emoji.advance(at: 0, visible: true, reducedMotion: true)
        _ = emoji.setOpen(true, at: 0)
        emoji.prepare(width: 294, coarse: true)
        let anchor = Rect(20, 0, 294, 36), viewport = Rect(0, 0, 334, 330)
        _ = emoji.preparePopup(anchor: anchor, viewport: viewport, coarse: true)
        emoji.advance(at: 0.2, visible: true, reducedMotion: true)
        _ = emoji.focusPicker(.cell(.main, 29), at: 0.2)
        #expect(emoji.picker.mainScroll > 0)
        let scrolled = emoji.scrollPicker(by: -10_000)
        #expect(scrolled && emoji.picker.mainScroll == 0)
        var raw = DisplayList(width: 334, height: 400)
        emoji.draw(in: Rect(20, 0, 294, emoji.contentHeight), into: &raw)
        emoji.drawPopup(anchor: anchor, viewport: viewport, into: &raw)
        let offscreen = try #require(raw.hits.first { $0.value == "forms.emoji.picker.main.29" })
        #expect(offscreen.accessibility.only == true && !offscreen.acceptsInput)
        // The host's first pass removes AX-only pointer records. Its later
        // composite still carries a stable keyboard anchor on a visible hit.
        let candidates = UICompositeNavigation.collapsing(raw.hits, stops: [:])
        let navigation = UILibrary.formPortNavigation(
            candidates, async: UILibraryAsyncOptionsState(), emoji: emoji)
        let grid = try #require(navigation.first { $0.keyboardID == "forms.emoji.picker.grid" }),
            keyboardID = try #require(grid.keyboardID)
        #expect(
            grid.value != offscreen.value,
            "Exercise a visible pointer fallback rather than the remembered physical cell")
        let remembered = try #require(emoji.picker.focus(for: keyboardID))
        #expect(remembered == .cell(.main, 29))
        _ = emoji.focusPicker(remembered, at: 0.3)
        #expect(emoji.picker.focused == .cell(.main, 29) && emoji.picker.mainScroll > 0)
    }

}
