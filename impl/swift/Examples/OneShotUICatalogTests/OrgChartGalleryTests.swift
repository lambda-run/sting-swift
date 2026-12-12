import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct OrgChartGalleryTests {
    @Test func exactLayoutOrgHasTwelveCardsWithOnlyStaffInitiallyFolded() {
        let state = UILibraryOrgChartState()
        #expect(
            state.model.allNodeIDs == [
                "ceo", "vpd", "pd", "bd", "vpe", "staff", "e1", "e2", "plat", "vps", "ae", "se",
            ])
        #expect(state.model.closed == ["staff"] && state.model.height == 420 && state.model.fit)
        #expect(
            state.model.descendantCount("ceo") == 11 && state.model.descendantCount("vpe") == 4
                && state.model.descendantCount("staff") == 2)
        #expect(
            state.model.name("ceo") == "Alex Lee" && state.model.name("e2") == "Bea Kim"
                && state.model.name("se") == "Chris Moe")
    }
    @Test func fixtureVisiblePositionsAndNestedFoldMemoryMatchAuthoredHierarchy() {
        var state = UILibraryOrgChartState()
        let measured = state.measure(width: 944, viewportWidth: 1280),
            body = Rect(20, 0, 944, measured)
        state.prepare(in: body, viewport: Rect(0, 0, 1280, 1000), at: 0, reducedMotion: true)
        #expect(state.model.visibleNodeIDs.count == 10 && state.model.treeWidth == 1130)
        #expect(
            state.model.placements.first { $0.id == "staff" }?.x == 384
                && state.model.placements.first { $0.id == "staff" }?.y == 240)
        #expect(
            state.model.placements.first { $0.id == "e1" }?.shown == false
                && state.model.placements.first { $0.id == "e2" }?.shown == false)
        let closed = state.activate("layout.orgchart.node.vpe", at: 0),
            opened = state.activate("layout.orgchart.node.vpe", at: 0)
        #expect(
            closed && opened && state.model.closed == ["staff"]
                && state.model.visibleNodeIDs.count == 10)
        let all = state.activate("layout.orgchart.expand", at: 0)
        #expect(all && state.model.visibleNodeIDs.count == 12 && state.model.treeWidth == 1322)
    }
    @Test func measuredCardOwnsExactHeaderCaptionFixedCanvasAndBottomTwenty() throws {
        for (width, viewportWidth, coarse) in [
            (294.0, 390.0, false), (944.0, 1280.0, false), (294.0, 390.0, true),
        ] {
            var state = UILibraryOrgChartState()
            let height = state.measure(width: width, viewportWidth: viewportWidth, coarse: coarse),
                body = Rect(20, 50, width, height)
            state.prepare(
                in: body, viewport: Rect(0, 0, viewportWidth, 1000), at: 0, reducedMotion: true,
                coarse: coarse)
            let content = try #require(state.contentBounds(in: body)),
                g = try #require(state.layout(in: body))
            #expect(content.y == body.y + 44 + Double(state.descriptionLines.count) * 16 + 16)
            #expect(
                g.canvas.height == 420
                    && abs(content.y + content.height + 20 - (body.y + height)) < 1e-9)
            var list = DisplayList(width: viewportWidth, height: 1000)
            state.draw(in: body, into: &list)
            #expect(
                list.hits.contains { $0.value == "layout.orgchart.expand" }
                    && list.hits.contains {
                        $0.value == "layout.orgchart.node.staff"
                            && $0.accessibility.expanded == false
                    })
            #expect(
                list.commands.contains {
                    if case .styledText(_, let runs, _, _) = $0 {
                        return runs.map(\.text).joined() == "Org chart"
                    }
                    return false
                })
        }
    }
    @Test func measurementAndDrawNeverChangeClockAndTimeZeroFocusIsAccepted() throws {
        var state = UILibraryOrgChartState()
        let height = state.measure(width: 294, viewportWidth: 390), body = Rect(20, 0, 294, height)
        state.prepare(in: body, viewport: Rect(0, 0, 390, 1000), at: 0, reducedMotion: true)
        let revision = state.model.geometryRevision
        for _ in 0..<10 { _ = state.measure(width: 294, viewportWidth: 390) }
        state.focus("layout.orgchart.node.vpd", at: 0)
        #expect(
            state.lastTime == 0 && state.model.focusedID == "layout.orgchart.node.vpd"
                && state.model.geometryRevision == revision)
        var a = DisplayList(width: 390, height: 1000), b = a
        state.draw(in: body, into: &a)
        state.draw(in: body, into: &b)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try encoder.encode(a) == encoder.encode(b))
        #expect(state.lastTime == 0 && !state.isAnimating && state.nextDeadline == nil)
    }
    @Test func branchKeyMousePanAndScrollUseTypedNativeBoundariesOnly() throws {
        var state = UILibraryOrgChartState()
        let height = state.measure(width: 294, viewportWidth: 390), body = Rect(20, 0, 294, height)
        state.prepare(in: body, viewport: Rect(0, 0, 390, 1000), at: 1, reducedMotion: true)
        let unsupported = state.key("ArrowRight", focused: "layout.orgchart.node.staff", at: 2),
            reserved = state.key(
                "Enter", focused: "layout.orgchart.node.staff", at: 2, modifiers: .command)
        #expect(!unsupported && !reserved && state.lastTime == 1 && state.model.closed == ["staff"])
        let opened = state.key("Enter", focused: "layout.orgchart.node.staff", at: 1)
        #expect(opened && !state.model.closed.contains("staff"))
        let g = try #require(state.layout(in: body)), x = g.viewport.x + g.viewport.width / 2,
            y = g.viewport.y + 3
        let began = state.beginPan(x: x, y: y, in: body, at: 1),
            moved = state.pan(x: x - 40, y: y, at: 1)
        state.endPan(at: 1)
        let effects = state.takeEffects()
        #expect(began && moved && effects == [.capturePointer(true), .capturePointer(false)])
        let outside = state.scrollResult(by: 50, horizontal: 20, atX: 0, y: 0, in: body, at: 2)
        #expect(
            !outside.handled && outside.remainderVertical == 50 && outside.remainderHorizontal == 20
                && state.lastTime == 1)
    }
    @Test func staleOrInvalidPreparationCannotMeasureAReplacementWidthOrChangeVisibility() {
        var state = UILibraryOrgChartState()
        let height = state.measure(width: 944, viewportWidth: 1280), body = Rect(20, 0, 944, height)
        state.prepare(in: body, viewport: Rect(0, 0, 1280, 1000), at: 5, reducedMotion: true)
        let revision = state.model.geometryRevision
        state.prepare(
            in: Rect(20, 0, 294, 100), viewport: Rect(0, 0, 390, 1000), at: 4, available: false)
        state.prepare(
            in: Rect(.nan, 0, 294, 100), viewport: Rect(0, 0, 390, 1000), at: 6, available: false)
        #expect(
            state.height == height && state.lastTime == 5
                && state.model.geometryRevision == revision && state.model.visible)
        state.prepare(in: body, viewport: Rect(0, 0, 1280, 1000), at: 6, available: false)
        #expect(
            !state.model.visible && !state.isAnimating && state.nextDeadline == nil
                && state.model.closed == ["staff"])
    }
}
