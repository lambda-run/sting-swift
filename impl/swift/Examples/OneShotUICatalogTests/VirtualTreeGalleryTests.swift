import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct VirtualTreeGalleryTests {
    @Test func exactSeededNestedMonorepoFixtureHasSourceCountsLabelsAndSizes() throws {
        let d = UILibraryVirtualTreeFixture.document
        #expect(d.entries.count == 10_229 && d.folderIDs.count == 227 && d.issues.isEmpty)
        #expect(d.entries.filter { !$0.folder }.count == 10_002)
        #expect(
            d.entries.prefix(5).map(\.id) == [
                "mono", "packages", "auth", "auth/components", "auth/components/0",
            ])
        #expect(
            d.entries.last?.id == "pkgjson" && d.entries.last?.label == "package.json"
                && d.entries.last?.count == "1.1 KB")
        let first = try #require(d.index["auth/components/0"]),
            hook = try #require(d.index["auth/hooks/0"]),
            test = try #require(d.index["auth/tests/49"])
        #expect(d.entries[first].label == "Header0.tsx" && d.entries[first].count == "7.5 KB")
        #expect(
            d.entries[hook].label == "useHeader0.ts"
                && d.entries[test].label == "Toolbar49.test.tsx")
        #expect(
            d.entries[first].depth == 4 && d.entries[first].siblings == 50
                && d.entries[first].position == 1)
        let packages = try #require(d.index["packages"]), auth = try #require(d.index["auth"])
        #expect(d.entries[packages].count == "25" && d.entries[auth].count == "8")
        let state = UILibraryVirtualTreeState()
        #expect(
            state.model.expanded == UILibraryVirtualTreeFixture.defaultExpanded
                && state.model.visibleIndices.count == 87 && state.model.selectedID == "mono")
    }
    @Test func expandAllRemountEndRevealOpenToastAndCollapseRestoresDefaults() throws {
        var s = UILibraryVirtualTreeState()
        let h = s.measure(width: 294, viewportWidth: 390), body = Rect(20, 0, 294, h),
            viewport = Rect(0, 0, 390, 1000)
        s.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        let initial = s.model.flattenRevision, expanded = s.activate("layout.big-tree.all", at: 0)
        #expect(
            expanded && s.all && s.model.visibleIndices.count == 10_229
                && s.model.flattenRevision == initial + 1 && s.model.selectedID == "mono"
                && s.model.scrollY == 0)
        let end = s.key("End", focused: "layout.big-tree.row.mono", at: 0)
        #expect(
            end && s.model.selectedID == "pkgjson" && s.model.mountedNodeIDs.contains("pkgjson")
                && s.model.scrollY == s.model.maximumScroll)
        let opened = s.key("Enter", focused: "layout.big-tree.row.pkgjson", at: 0),
            effects = s.takeEffects()
        #expect(
            opened && effects.contains(.focus("layout.big-tree.row.pkgjson"))
                && effects.contains(.opened(id: "pkgjson", label: "package.json")))
        var list = DisplayList(width: 390, height: 1000)
        s.draw(in: body, focused: "layout.big-tree.row.pkgjson", into: &list)
        let last = try #require(list.hits.first { $0.value == "layout.big-tree.row.pkgjson" })
        #expect(
            last.accessibility.positionInSet == 3 && last.accessibility.setSize == 3
                && last.accessibility.level == 1 && last.accessibility.checked == true
                && last.accessibility.only == false)
        #expect(
            list.hits.filter { $0.accessibility.role == .row }.count <= 25
                && list.commands.count < 500)
        let collapsed = s.activate("layout.big-tree.all", at: 0)
        #expect(
            collapsed && !s.all && s.model.visibleIndices.count == 87
                && s.model.expanded == UILibraryVirtualTreeFixture.defaultExpanded
                && s.model.selectedID == "mono" && s.model.scrollY == 0)
    }
    @Test func fullExpansionWarmPrepareAndScrollingNeverFlattenOrMeasureDocumentAgain() throws {
        var s = UILibraryVirtualTreeState()
        let h = s.measure(width: 944, viewportWidth: 1280), body = Rect(20, 0, 944, h),
            viewport = Rect(0, 0, 1280, 1000)
        s.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        let expanded = s.activate("layout.big-tree.all", at: 0)
        #expect(expanded)
        let flat = s.model.flattenRevision, prefix = s.model.prefixRevision,
            metrics = s.metricRevision, tree = try #require(s.contentBounds(in: body))
        for _ in 0..<24 {
            let scrolled = s.scrollResult(
                by: 310, horizontal: 12, atX: tree.x + 100, y: tree.y + 100, in: body, at: 0)
            #expect(scrolled.handled && scrolled.remainderHorizontal == 0)
            s.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
            _ = s.measure(width: 944, viewportWidth: 1280)
            var list = DisplayList(width: 1280, height: 1000)
            s.draw(in: body, into: &list)
            #expect(
                list.hits.filter { $0.accessibility.role == .row }.count <= 26
                    && list.commands.count < 500)
        }
        #expect(
            s.model.flattenRevision == flat && s.model.prefixRevision == prefix
                && s.metricRevision == metrics)
        var a = DisplayList(width: 1280, height: 1000), b = a
        s.draw(in: body, into: &a)
        s.draw(in: body, into: &b)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try encoder.encode(a) == encoder.encode(b))
    }
    @Test func coarseRowsReservedKeysNoRenameAndUnavailableLifecycleRemainSourceFaithful() throws {
        var s = UILibraryVirtualTreeState()
        let h = s.measure(width: 294, viewportWidth: 390, coarse: true), body = Rect(20, 0, 294, h),
            viewport = Rect(0, 0, 390, 1000)
        s.prepare(in: body, viewport: viewport, at: 2, reducedMotion: true, coarse: true)
        #expect(s.model.rowHeight == 36 && s.model.pageViewportHeight == 338)
        let page = s.key("PageDown", focused: "layout.big-tree.row.mono", at: 2)
        #expect(page && s.model.selectedID == "auth/components/4")
        let rename = s.key("F2", focused: "layout.big-tree.row.auth/components/4", at: 2),
            type = s.key("B", focused: "layout.big-tree.row.auth/components/4", at: 2),
            reserved = s.key(
                "End", focused: "layout.big-tree.row.auth/components/4", at: 2, modifiers: .command)
        #expect(!rename && !type && !reserved)
        s.prepare(in: Rect(20, 0, 944, 100), viewport: viewport, at: 1, available: false)
        #expect(s.lastTime == 2 && s.model.visible && s.height == h)
        s.prepare(in: body, viewport: viewport, at: 3, available: false, coarse: true)
        let hidden = s.activate("layout.big-tree.all", at: 3)
        #expect(!hidden && !s.model.visible && !s.isAnimating && s.nextDeadline == nil)
        let outside = s.scrollResult(by: 30, horizontal: 20, atX: 0, y: 0, in: body, at: 3)
        #expect(outside.remainderVertical == 30 && outside.remainderHorizontal == 20)
    }
    @Test func permanentUnmountDropsPendingFocusAndRejectsLaterCallbacksAndRepreparation() {
        var s = UILibraryVirtualTreeState()
        let h = s.measure(width: 294, viewportWidth: 390), body = Rect(20, 0, 294, h),
            viewport = Rect(0, 0, 390, 1000)
        s.prepare(in: body, viewport: viewport, at: 4)
        let end = s.key("End", focused: "layout.big-tree.row.mono", at: 4)
        #expect(end && s.model.focusedID == nil && s.model.selectedID == "pkgjson")
        s.unmount(at: 4)
        let effects = s.takeEffects(), activate = s.activate("layout.big-tree.all", at: 5),
            key = s.key("Home", focused: "layout.big-tree.row.pkgjson", at: 5)
        s.focus("layout.big-tree.row.mono", at: 5)
        s.hover("layout.big-tree.row.mono", at: 5)
        s.prepare(in: body, viewport: viewport, at: 5)
        _ = s.measure(width: 944, viewportWidth: 1280)
        var list = DisplayList(width: 390, height: 1000)
        s.draw(in: body, into: &list)
        let laterEffects = s.takeEffects()
        #expect(s.isDisposed && !activate && !key && effects.isEmpty && laterEffects.isEmpty)
        #expect(
            s.height == 0 && s.lastTime == 4 && s.model.bounds.width == 0
                && s.model.clip.height == 0 && s.model.mountedPositions.isEmpty
                && s.model.focusedID == nil)
        #expect(
            !s.isAnimating && s.nextDeadline == nil && list.hits.isEmpty && list.commands.isEmpty)
    }
    @Test func coarseMeasurementAndPartialViewportClipActionAndSourceMountedWindow() throws {
        var s = UILibraryVirtualTreeState()
        let h = s.measure(width: 294, viewportWidth: 390, coarse: true), body = Rect(20, 0, 294, h),
            action = try #require(s.actionBounds(in: Rect(20, 0, 294, h)))
        #expect(action.height == 36)
        let viewport = Rect(0, action.y + 18, 390, 1000)
        s.prepare(in: body, viewport: viewport, at: 0, coarse: true)
        var list = DisplayList(width: 390, height: 1000)
        s.draw(in: body, into: &list)
        let hit = try #require(list.hits.first { $0.value == "layout.big-tree.all" })
        #expect(hit.rect == action.clipped(to: viewport) && hit.rect.height == 18)
        #expect(
            list.commands.contains {
                if case .clip(let rect) = $0 { return rect == hit.rect }
                return false
            })
        #expect(s.model.mountedPositions == Array(0...15))
        s.prepare(in: body, viewport: Rect(0, 0, 390, 1000), at: 0, reducedMotion: true)
        #expect(s.model.rowHeight == 28 && s.model.mountedPositions == Array(0...18))
        s.focus("layout.big-tree.row.mono", at: 0)
        #expect(s.model.focusedID == "layout.big-tree.row.mono")
        s.focus("layout.big-tree.all", at: 0)
        #expect(s.model.focusedID == nil)
    }
}
