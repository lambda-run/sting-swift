import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct SplitPanesGalleryTests {
    private func prepare(
        _ state: inout UILibrarySplitPanesState, width: Double = 1000, viewportWidth: Double = 1200,
        at time: Double = 0, coarse: Bool = false
    ) -> Rect {
        _ = state.measure(width: width, viewportWidth: viewportWidth, at: time, coarse: coarse)
        let body = Rect(0, 0, width, state.height)
        state.prepare(
            in: body, viewport: Rect(0, 0, viewportWidth, 1200), at: time, reducedMotion: true,
            coarse: coarse)
        return body
    }
    @Test func sourceFixturesNestWithSourceSizesAndResponsiveHeight() throws {
        var state = UILibrarySplitPanesState()
        let body = prepare(&state)
        #expect(state.outer.size == 26 && state.inner.size == 62)
        #expect(
            state.contentBounds.height == 342 && state.outer.layout?.horizontal == true
                && state.inner.layout?.horizontal == false)
        #expect(state.editorBounds.y == state.terminalBounds.y - state.editorBounds.height + 1)
        var list = DisplayList(width: 1200, height: 1200)
        state.draw(in: body, into: &list)
        let dividers = list.hits.filter { $0.accessibility.role == .separator }
        #expect(
            dividers.count == 2
                && Set(dividers.compactMap(\.accessibility.label)) == [
                    "Resize explorer", "Resize terminal",
                ])
        #expect(
            state.tree.visible.map { state.tree.document.entries[$0].label } == [
                "src", "components", "Button.tsx", "Dialog.tsx", "main.tsx", "public",
                "package.json",
            ])
        #expect(
            UILibrarySplitPanesState.editorLines.count == 6
                && UILibrarySplitPanesState.terminalLines[1] == "  Ready in 640 ms")
        _ = prepare(&state, width: 330, viewportWidth: 390, at: 1, coarse: true)
        #expect(
            state.contentBounds.height == 562 && state.outer.layout?.horizontal == false
                && state.outer.layout?.divider.height == 32)
    }
    @Test func nestedDragAndKeyboardDoNotMutateTheOtherSplit() throws {
        var state = UILibrarySplitPanesState()
        _ = prepare(&state)
        let g = try #require(state.outer.layout), x = g.divider.x + g.divider.width / 2,
            y = g.divider.y + 50
        let start = state.pointerDown(
            UILibrarySplitPanesState.explorerDivider, id: 4, x: x, y: y, at: 1)
        let move = state.pointerMove(id: 4, x: g.bounds.x + g.bounds.width / 2, y: y, at: 2)
        #expect(start && move && state.outer.size == 50 && state.inner.size == 62)
        let cancel = state.pointerUp(id: 4, x: x, y: y, cancelled: true, at: 3)
        #expect(cancel && !state.isCapturing && state.outer.size == 50)
        let key = state.key("End", focused: UILibrarySplitPanesState.terminalDivider, at: 4)
        #expect(key && state.inner.size == 85 && state.outer.size == 50)
        let reset = state.doubleClick(UILibrarySplitPanesState.terminalDivider, at: 5)
        #expect(reset && state.inner.size == 62)
        let close = state.setDividerValue(10, for: UILibrarySplitPanesState.explorerDivider, at: 6)
        #expect(
            close && state.outer.size == 0 && state.explorerBounds.width == 0
                && state.editorBounds.width > 900)
    }
    @Test func explorerSelectionCollapseAndScrollHaveRealFocusEffectsAndRemainders() {
        var state = UILibrarySplitPanesState()
        _ = prepare(&state, width: 330, viewportWidth: 390, coarse: true)
        let selected = state.activate("layout.split.tree.row.dialog", at: 1)
        #expect(selected && state.tree.selected == "dialog")
        #expect(state.takeEffects().contains(.focus("layout.split.tree.row.dialog")))
        let parent = state.key("ArrowLeft", focused: "layout.split.tree.row.dialog", at: 2)
        #expect(parent && state.tree.selected == "components")
        let collapse = state.activate("layout.split.tree.collapse.src", at: 3)
        #expect(collapse && !state.tree.expanded.contains("src") && state.tree.selected == "src")
        let expand = state.activate("layout.split.tree.row.src", at: 4)
        #expect(expand && state.tree.expanded.contains("src"))
        let r = state.explorerBounds,
            result = state.scroll(by: 500, horizontal: 500, x: r.x + 20, y: r.y + 50, at: 5)
        #expect(
            result.consumedVertical > 0 && result.remainderVertical > 0
                && result.remainderHorizontal == 500)
        let outside = state.scroll(by: 12, horizontal: 3, x: -10, y: -10, at: 6)
        #expect(
            !outside.handled && outside.remainderVertical == 12 && outside.remainderHorizontal == 3)
    }
    @Test func warmDrawIsStableAndUnmountReleasesCaptureAndRejectsInput() throws {
        var state = UILibrarySplitPanesState()
        let body = prepare(&state, width: 700, viewportWidth: 900)
        var a = DisplayList(width: 900, height: 1200), b = a
        state.draw(in: body, into: &a)
        state.draw(in: body, into: &b)
        #expect(try canonicalTestJSON(a) == canonicalTestJSON(b))
        let g = try #require(state.outer.layout),
            start = state.pointerDown(
                UILibrarySplitPanesState.explorerDivider, id: 12, x: g.divider.x + 3,
                y: g.divider.y + 10, at: 1)
        #expect(start)
        _ = state.takeEffects()
        state.unmount(at: 2)
        #expect(
            !state.isCapturing && !state.isAnimating && state.nextDeadline == nil
                && state.takeEffects() == [.capturePointer(12, false)])
        let reset = state.doubleClick(UILibrarySplitPanesState.explorerDivider, at: 3)
        #expect(!reset)
    }
}
