import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct ContainerPortsGalleryTests {
    private func prepared(width: Double = 700) -> UILibraryContainerPortsState {
        var s = UILibraryContainerPortsState()
        let viewport = Rect(0, 0, width + 40, 1200)
        s.measure(
            .init(
                fullWidth: width,
                columnWidth: width,
                viewport: viewport,
                at: 0))
        s.prepare(
            .init(
                bodies: Dictionary(
                    uniqueKeysWithValues: s.heights.map { ($0.key, Rect(20, 0, width, $0.value)) }),
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        return s
    }
    @Test func sourceOrderAndRowHeightsShareOneCatalogDefinition() throws {
        #expect(
            Array(UILibrary.componentTitles[159...161]) == [
                "Split panes", "Tree view · 10k nodes", "Accordion · composable",
            ])
        let layout = try #require(UILibrary.navigationGroups.first { $0.id == "layout" })
        #expect(layout.items.map(\.target) == [142, 51, 65, 160, 61, 159, 143, 144])
        let data = try #require(UILibrary.navigationGroups.first { $0.id == "data" })
        #expect(data.items.map(\.target).prefix(5) == [59, 12, 38, 161, 50])
        for width in [390.0, 768, 1280] {
            var state = UILibraryState()
            state.containerPorts.measure(
                .init(
                    fullWidth: UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40,
                    columnWidth: max(0, UILibrary.card(160, width: width).width - 40),
                    viewport: Rect(0, 0, width, 1000),
                    at: 0))
            UILibrary.withComponentHeights(state: state) {
                for i in 159...161 {
                    #expect(
                        UILibrary.card(i, width: width).height == state.containerPorts.heights[i])
                }
                #expect(
                    UILibrary.card(159, width: width).width == UILibrary.contentWidth(width)
                        - UILibrary.inset * 2)
            }
        }
    }
    @Test func copiedCatalogRetainsIndependentPaneAndTreeStateWithoutStackGrowth() {
        var a = UILibraryState()
        a.containerPorts = prepared()
        let b = a
        let resized = a.containerPorts.split.setDividerValue(
            50, for: UILibrarySplitPanesState.explorerDivider, at: 0)
        let expanded = a.containerPorts.tree.activate("layout.big-tree.all", at: 0)
        #expect(
            resized && expanded && a.containerPorts.split.outer.size == 50
                && b.containerPorts.split.outer.size == 26)
        #expect(
            a.containerPorts.tree.model.visibleIndices.count == 10_229
                && b.containerPorts.tree.model.visibleIndices.count == 87)
        #expect(MemoryLayout<UILibraryState>.size <= 28 * 1024)
    }
    @Test func selectedOffscreenTreeRowRemainsNavigationAnchorWithoutChangingAXHits() throws {
        var s = prepared(width: 294)
        _ = s.tree.activate("layout.big-tree.all", at: 0)
        let body = Rect(20, 0, 294, s.tree.height), viewport = Rect(0, 0, 390, 1200)
        s.tree.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        let tree = try #require(s.tree.contentBounds(in: body))
        let scroll = s.tree.scrollResult(
            by: 2000, atX: tree.x + 10, y: tree.y + 20, in: body, at: 0)
        #expect(scroll.handled && s.tree.model.scrollY == 2000)
        var list = DisplayList(width: 390, height: 1200)
        s.draw(160, in: body, into: &list)
        let source = try #require(list.hits.first { $0.value == "layout.big-tree.row.mono" })
        #expect(source.accessibility.only == true && source.accessibility.role == .row)
        let candidates = s.navigationCandidates(list.hits)
        let anchor = try #require(candidates.first { $0.value == source.value })
        #expect(anchor.acceptsInput && anchor.accessibility.role == .button)
        #expect(candidates.filter { $0.value.hasPrefix("layout.big-tree.row.") }.count == 1)
        #expect(list.hits.first { $0.value == source.value }?.accessibility.only == true)
    }
    @Test func actualAXDividerEditsRouteByStableIdentityAndUnmountIsPermanent() throws {
        var s = prepared()
        let body = Rect(20, 0, 700, s.split.height)
        var list = DisplayList(width: 740, height: 1200)
        s.draw(159, in: body, into: &list)
        var divider = try #require(
            list.hits.first { $0.value == UILibrarySplitPanesState.explorerDivider })
        #expect(
            divider.accessibility.role == .separator && divider.accessibility.orientation == .vertical
        )
        divider.value = "43"
        let applied = s.activate(divider, at: 0)
        #expect(applied && s.split.outer.size == 43)
        let opened = s.activate("data.shortcuts.trigger", at: 0)
        divider.value = "65"
        let obscured = s.activate(divider, at: 0)
        #expect(opened && s.isModal && !obscured && s.split.outer.size == 43)
        s.unmount(at: 0)
        let stale = s.activate("layout.big-tree.all", at: 1)
        #expect(!stale && s.tree.isDisposed && !s.isAnimating && s.nextDeadline == nil)
        var disposed = DisplayList(width: 740, height: 1200)
        s.draw(159, in: body, into: &disposed)
        #expect(disposed.commands.isEmpty && disposed.hits.isEmpty)
    }
}
