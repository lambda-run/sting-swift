import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct CodeTabsGalleryTests {
    private func prepare(
        _ state: inout UILibraryState, width: Double = 1280, at time: Double = 0,
        reduced: Bool = true
    ) -> Double {
        let viewport = Rect(0, UILibrary.contentTop - 8, width, 1600 - UILibrary.contentTop + 8)
        state.codeTabs.measure(
            width: UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40, viewportWidth: width,
            at: time)
        let scroll = UILibrary.withComponentHeights(state: state) {
            UILibrary.navigationScrollTarget(154, width: width, height: 1600)
        }
        state.codeTabs.prepare(
            in: UILibrary.codeTabsBody(width: width, scroll: scroll), viewport: viewport, at: time,
            reducedMotion: reduced)
        return scroll
    }
    @Test func composedSpecimensKeepSourceOrderAndShareMeasuredHeight() throws {
        let code = try #require(UILibrary.navigationGroups.first { $0.id == "code" })
        let codeIndex = try #require(code.items.firstIndex { $0.target == 154 })
        #expect(code.items[codeIndex - 1].target == 156 && code.items[codeIndex + 1].target == 96)
        #expect(
            UILibrary.navigationGroups.first { $0.id == "data" }?.items.map(\.target) == [
                59, 12, 38, 161, 50, 60, 164, 148, 149, 155, 66, 171, 53,
            ])
        for width in [320.0, 390, 768, 1280] {
            var state = UILibraryState()
            _ = prepare(&state, width: width)
            UILibrary.withComponentHeights(state: state) {
                let card = UILibrary.card(154, width: width)
                #expect(
                    card.height == state.codeTabs.height
                        && card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
                #expect(
                    UILibrary.card(96, width: width).y + 1e-8 >= card.y + card.height
                        + UILibrary.cardGap)
            }
        }
    }
    @Test func changingTabMovesFollowingCardsByTheActualAnimatedHeight() {
        var state = UILibraryState()
        _ = prepare(&state, at: 0, reduced: false)
        let before = UILibrary.withComponentHeights(state: state) {
            UILibrary.card(96, width: 1280).y
        }
        let accepted = state.codeTabs.activate(
            state.codeTabs.model.tabID("cURL", id: UILibraryCodeTabsState.id), at: 0.1)
        #expect(accepted)
        _ = prepare(&state, at: 0.2, reduced: false)
        let middle = UILibrary.withComponentHeights(state: state) {
            UILibrary.card(96, width: 1280).y
        }
        _ = prepare(&state, at: 0.6, reduced: false)
        let after = UILibrary.withComponentHeights(state: state) {
            UILibrary.card(96, width: 1280).y
        }
        #expect(after < middle && middle < before)
        #expect(!state.codeTabs.isAnimating)
    }
    @Test func copyKeepsExactSelectedPayloadWithoutFakeClipboardOrFocusAcceptance() throws {
        var state = UILibraryState()
        _ = prepare(&state)
        let selected = state.codeTabs.activate(
            state.codeTabs.model.tabID("Python", id: UILibraryCodeTabsState.id), at: 0.1)
        #expect(selected)
        let copied = state.codeTabs.activate("code.tabs.copy", at: 0.2)
        #expect(copied)
        let effects = state.codeTabs.model.drainEffects()
        let request = try #require(
            effects.compactMap { effect -> UICodeTabs.CopyRequest? in
                if case .clipboardWrite(let request) = effect { return request }
                return nil
            }.first)
        #expect(
            request.text == UICodeTabs.examples[1].code && state.codeTabs.model.feedback == .idle)
        #expect(state.codeTabs.model.navigation.focusedID == nil)
        #expect(
            !effects.contains {
                if case .announcement = $0 { return true }
                return false
            })
    }
    @Test func copiedCatalogsKeepCodeAndInlineDateOwnershipIndependent() {
        var original = UILibraryState()
        _ = prepare(&original)
        var copy = original
        _ = copy.codeTabs.activate(
            copy.codeTabs.model.tabID("Python", id: UILibraryCodeTabsState.id), at: 1)
        _ = copy.datePorts.inline.activate("dates.inline.clear", at: 1)
        #expect(
            original.codeTabs.model.selectedLabel == "JavaScript"
                && copy.codeTabs.model.selectedLabel == "Python")
        #expect(
            original.datePorts.inline.model.value.start != nil
                && copy.datePorts.inline.model.value.start == nil)
        print(
            "Gallery state bytes: \(MemoryLayout<UILibraryState>.size); inline owner bytes: \(MemoryLayout<UILibraryDatePortsState>.size)"
        )
    }
    @Test func warmCatalogDrawingDoesNotRetokenizeAndRovesOnlyTheSelectedTab() {
        var state = UILibraryState()
        let scroll = prepare(&state, width: 390)
        let revision = state.codeTabs.model.preparationRevision
        var presentation = UILibraryPresentation()
        presentation.reduceMotion = true
        let list = UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(
                state: state, width: 390, height: 1600, scroll: scroll, presentation: presentation)
        }
        let tabs = list.hits.filter {
            state.codeTabs.model.label(forTabID: $0.value, id: UILibraryCodeTabsState.id) != nil
        }
        let candidates = state.codeTabs.navigationCandidates(tabs)
        #expect(!tabs.isEmpty && candidates.count == 1)
        #expect(
            state.codeTabs.model.label(forTabID: candidates[0].value, id: UILibraryCodeTabsState.id)
                == "JavaScript")
        #expect(state.codeTabs.model.preparationRevision == revision)
        #expect(list.hits.contains { $0.value == "code.tabs.copy" })
    }
}
