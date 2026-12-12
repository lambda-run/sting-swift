import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct ToolbarLinksGalleryTests {
    @Test func authoredFormattingFixtureMatchesSourceDefaultsAndInsertLinkHasNoInventedHandler() {
        var model = UILibrary.toolbarFixture()
        model.prepare(width: 260)
        #expect(model.marks == ["bold"] && model.alignment == "start" && model.pinned)
        #expect(model.range.values == ["week"] && model.weekends.values == ["on"])
        let effect = model.activate("format.link", at: 0)
        #expect(effect == .action("link") && model.marks == ["bold"])
        let revision = model.layoutRevision
        for _ in 0..<100 { model.prepare(width: 260) }
        #expect(model.layoutRevision == revision)
    }
    @Test func composedFixtureRouterAndDocsHaveDifferentNativeEffects() {
        var model = UILibrary.linksAsButtonsFixture()
        model.prepare(width: 260)
        let routed = model.activate("navigation.links.pricing", at: 0)
        #expect(
            routed == .route("#pages")
                && model.announcement == "Navigated to #pages without a page load")
        let docs = model.activate("navigation.links.docs", at: 0)
        #expect(docs == .navigate("#navigation", newContext: false, modifiers: []))
        model.setOpen(true, at: 0)
        model.focusMenu("navigation.links.reports")
        let menu = model.key(.enter, at: 0)
        #expect(menu == .route("#reports") && model.open)
    }
    @Test func rawAccessibilityAndHostNavigationUseSeparateCompositeCollections() {
        var model = UILibrary.toolbarFixture()
        model.prepare(width: 500)
        model.toolbar.focus("align.center")
        var list = DisplayList(width: 500, height: 600)
        list.hits.append(HitRegion(Rect(0, 0, 20, 20), .choose, "before"))
        model.draw(id: "navigation.toolbar", in: Rect(0, 30, 500, 500), into: &list)
        list.hits.append(HitRegion(Rect(0, 570, 20, 20), .choose, "after"))
        let raw = list.hits
        let collapsed = UICompositeNavigation.collapsing(raw, stops: model.navigationStops())
        let inputs = collapsed.filter { $0.accessibility.role != .staticText && $0.acceptsInput }
        #expect(
            inputs.map { $0.keyboardID ?? $0.value } == [
                "before", "navigation.toolbar.format", "navigation.toolbar.range",
                "navigation.toolbar.weekends", "after",
            ])
        #expect(inputs[1].value == "navigation.toolbar.format.align.center")
        #expect(raw.contains { $0.accessibility.role == .toolbar && !$0.acceptsInput })
        #expect(raw.first { $0.value == "navigation.toolbar.preview" }?.acceptsInput == false)
        #expect(inputs.last?.value == "after")
    }
}
