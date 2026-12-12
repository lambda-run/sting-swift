import Foundation
import Testing
import StingRender
import OneShotUICatalogSupport

struct AccordionComponentTests {
    @Test func everyGalleryCardIsDiscoverableFromTheCatalog() {
        #expect(UILibrary.componentTitles.count == UILibrary.componentCount)
        #expect(Set(UILibrary.componentTitles).count == UILibrary.componentCount)
        let list = UILibrary.draw(state: UILibraryState(), width: 390, height: 560)
        #expect(
            list.hits.contains {
                $0.value == "library.catalog" && $0.accessibility.label == "Browse all components"
            })
    }
    let items = [
        UIAccordionItem("a", "First", "The first panel."),
        UIAccordionItem("b", "Second", "The second panel."),
        UIAccordionItem("c", "Locked", "Unavailable content", enabled: false),
    ]
    @Test func singleModeRetainsAnOpenItemUnlessCollapsibleAndFiltersStaleIDs() {
        var state = UIAccordionState(
            items, mode: .single(collapsible: false), open: ["a", "b", "missing"])
        #expect(state.open == ["a"])
        let unchanged = state.toggle("a")
        #expect(!unchanged && state.open == ["a"])
        let changed = state.toggle("b")
        #expect(changed && state.open == ["b"])
        let locked = state.toggle("c")
        #expect(!locked && state.open == ["b"])
        state.setMode(.single(collapsible: true))
        let closed = state.toggle("b")
        #expect(closed && state.open.isEmpty)
    }
    @Test func multipleModeAndDisabledStatePreserveValues() {
        var state = UIAccordionState(items, mode: .multiple, open: ["a"])
        _ = state.toggle("b")
        #expect(state.open == ["a", "b"])
        state.disabled = true
        let locked = state.toggle("a")
        #expect(!locked && state.open == ["a", "b"])
        #expect(state.focus(from: "a", toward: .next) == nil)
        state.disabled = false
        state.setMode(.single(collapsible: true))
        #expect(state.open == ["a"])
        let duplicate = UIAccordionState(items + [items[0]], mode: .multiple)
        #expect(duplicate.items.count == 3)
        #expect(state.focus(from: "b", toward: .next) == "a")
        #expect(state.focus(from: "a", toward: .previous) == "b")
        #expect(state.focus(from: nil, toward: .last) == "b")
    }
    @Test func animatedHeightMovesHeadersWithTheirHitsAndClosingRemovesAccessibleContent() throws {
        let state = UIAccordionState(items, mode: .multiple, open: ["a"]),
            rect = Rect(20, 20, 300, 300)
        let closed = UIAccordionLayout(state, in: rect, positions: ["a": 0]),
            half = UIAccordionLayout(state, in: rect, positions: ["a": 0.5]),
            full = UIAccordionLayout(state, in: rect)
        #expect(
            closed.rows[1].header.y < half.rows[1].header.y
                && half.rows[1].header.y < full.rows[1].header.y)
        var list = DisplayList(width: 340, height: 350)
        UIAccordion.draw(state, id: "fixture", in: rect, positions: ["a": 0.5],
            toggleAction: .disclosureToggle, into: &list)
        #expect(list.hits.first { $0.value == "b" }?.rect == half.rows[1].header)
        #expect(list.hits.first { $0.value == "a" }?.accessibility.expanded == true)
        #expect(!list.hits.contains { $0.value == "The first panel." })
        var closing = state
        closing.setOpen([])
        list = DisplayList(width: 340, height: 350)
        UIAccordion.draw(closing, id: "fixture", in: rect, positions: ["a": 0.8],
            toggleAction: .disclosureToggle, into: &list)
        #expect(!list.hits.contains { $0.value == "The first panel." })
        #expect(!list.hits.contains { $0.action == .disclosureToggle && $0.value == "c" })
        let restored = try JSONDecoder().decode(DisplayList.self, from: JSONEncoder().encode(list))
        #expect(restored.hits.first { $0.value == "a" }?.accessibility.expanded == false)
    }
    @Test func interruptedMotionKeepsContinuityAndReducedMotionSnaps() {
        var motion = ControlMotion()
        motion.beginFrame(at: 0)
        _ = motion.value(0, for: "a", style: UIAccordion.motionStyle)
        motion.endFrame()
        motion.beginFrame(at: 0.1)
        _ = motion.value(1, for: "a", style: UIAccordion.motionStyle)
        motion.endFrame()
        motion.beginFrame(at: 0.2)
        let opening = motion.value(1, for: "a", style: UIAccordion.motionStyle)
        let reversing = motion.value(0, for: "a", style: UIAccordion.motionStyle)
        motion.endFrame()
        #expect(opening > 0 && opening < 1 && opening == reversing)
        motion.beginFrame(at: 0.21, reducedMotion: true)
        let reduced = motion.value(1, for: "a", style: UIAccordion.motionStyle)
        motion.endFrame()
        #expect(reduced == 1 && !motion.isAnimating)
    }
}
