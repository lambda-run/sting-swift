import Foundation
import Testing
import OneShotUI
@testable import StingRender
@testable import OneShotUICatalogSupport

@Suite("Settings and shortcuts catalog integration") struct SettingsShortcutIntegrationTests {
    private func prepare(
        _ state: inout UILibraryState, index: Int, width: Double = 1280, at time: Double = 0
    ) -> Double {
        let viewport = Rect(0, 164, width, 1236),
            usable = UILibrary.contentWidth(width) - UILibrary.inset * 2,
            columns = UILibrary.columns(width: width)
        state.containerPorts.measure(
            .init(
                fullWidth: max(0, usable - 40),
                columnWidth: max(
                    0, (usable - Double(columns - 1) * UILibrary.cardGap) / Double(columns) - 40),
                viewport: viewport,
                at: time))
        return UILibrary.withComponentHeights(state: state) {
            let offset = UILibrary.navigationScrollTarget(index, width: width, height: 1400)
            state.containerPorts.prepare(
                .init(
                    bodies: UILibrary.containerPortBodies(width: width, scroll: offset),
                    viewport: viewport,
                    overlayViewport: Rect(0, 0, width, 1400),
                    at: time,
                    reducedMotion: true))
            return offset
        }
    }
    @Test func newCardsFollowSourceOrderAndMeasuredHeights() throws {
        let data = try #require(UILibrary.navigationGroups.first { $0.id == "data" }),
            pages = try #require(UILibrary.navigationGroups.first { $0.id == "pages" })
        #expect(
            data.items.map(\.target) == [59, 12, 38, 161, 50, 60, 164, 148, 149, 155, 66, 171, 53])
        #expect(pages.items.map(\.target) == [22, 135, 172, 136, 137, 138])
        for width in [390.0, 1280] {
            for index in [171, 172] {
                var state = UILibraryState()
                _ = prepare(&state, index: index, width: width)
                UILibrary.withComponentHeights(state: state) {
                    #expect(
                        UILibrary.card(index, width: width).height
                            == state.containerPorts.heights[index])
                }
            }
        }
    }
    @Test func modalExcludesBackgroundActionsAndDrawingHits() {
        var state = UILibraryState()
        let offset = prepare(&state, index: 171)
        let opened = state.containerPorts.activate("data.shortcuts.trigger", at: 0.1)
        #expect(opened)
        _ = prepare(&state, index: 171, at: 0.7)
        let foreign = state.containerPorts.activate("pages.settings.nav.appearance", at: 0.7)
        #expect(!foreign)
        var p = UILibraryPresentation()
        p.time = 0.7
        p.hintTime = 0.7
        p.reduceMotion = true
        let list = UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(state: state, width: 1280, height: 1400, scroll: offset, presentation: p)
        }
        #expect(state.containerPorts.isModal)
        #expect(
            list.hits.contains {
                $0.value == "data.shortcuts.outside" && $0.rect == Rect(0, 0, 1280, 1400)
            })
        #expect(list.hits.contains { $0.value == "data.shortcuts.close" })
        #expect(list.hits.allSatisfy { $0.value.hasPrefix("data.shortcuts.") })
    }
    @Test func copiedCatalogOwnsIndependentSaveAndDialogState() {
        var state = UILibraryState()
        _ = prepare(&state, index: 172)
        let copy = state
        let changed = state.containerPorts.settings.updateField(
            id: "pages.settings.row.name", text: "Ada", at: 0.1)
        #expect(changed)
        #expect(state.containerPorts.settings.model.value("name") == .string("Ada"))
        #expect(copy.containerPorts.settings.model.value("name") == .string("Alex Lee"))
        #expect(copy.containerPorts.settings.nextDeadline == nil && !copy.containerPorts.isModal)
    }
}
