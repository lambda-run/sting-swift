import Foundation
import Testing
import StingProtocol
import StingRender
import OneShotUICatalogSupport

struct UIListComponentTests {
    @Test func virtualListClampsAfterCollapseAndRevealsKeyboardSelection() {
        let viewport = Rect(100, 40, 300, 95)
        let list = UIListLayout(in: viewport, count: 100, scroll: 48)
        #expect(Array(list.visibleRange) == [1, 2, 3, 4])
        #expect(list.row(1).y == 24)
        #expect(list.revealing(0) == 0)
        #expect(list.revealing(99) == 3105)
        #expect(UIListLayout(in: viewport, count: 2, scroll: 3105).scroll == 0)
        #expect(UIListLayout(in: viewport, count: 0, scroll: .infinity).visibleRange.isEmpty)
        #expect(UIListLayout(in: Rect(0, 0, 300, 0), count: 100).visibleRange.isEmpty)
    }
    @Test func listMotionPreservesContinuityOnReversalAndStopsAtRest() throws {
        var motion = UIListMotion()
        _ = motion.positions(for: ["a": 0, "b": 32], at: 0)
        let beginning = motion.positions(for: ["a": 32, "b": 0], at: 0.1)
        #expect(beginning["a"] == 0 && beginning["b"] == 32 && motion.isAnimating)
        let middle = motion.positions(for: ["a": 32, "b": 0], at: 0.22)
        let y = try #require(middle["a"])
        #expect(y > 0 && y < 32)
        let reversed = motion.positions(for: ["a": 0, "b": 32], at: 0.22)
        #expect(reversed["a"] == middle["a"] && reversed["b"] == middle["b"])
        let settled = motion.positions(for: ["a": 0, "b": 32], at: 4)
        #expect(settled["a"] == 0 && settled["b"] == 32 && !motion.isAnimating)
        _ = motion.positions(for: ["new": 64], at: 5)
        #expect(motion.trackedIDs == ["new"] && motion.movingIDs.isEmpty)
    }
    @Test func reducedMotionAndFilterChangesSnapAndReleaseOffscreenRows() {
        var motion = UIListMotion()
        _ = motion.positions(for: ["a": 0, "b": 32], at: 0)
        let reduced = motion.positions(for: ["b": 0], at: 0.1, reducedMotion: true)
        #expect(reduced == ["b": 0] && !motion.isAnimating)
        let filtered = motion.positions(for: ["b": 96], at: 0.2, snap: true)
        #expect(filtered == ["b": 96] && !motion.isAnimating)
        #expect(motion.positions(for: [:], at: 1).isEmpty && motion.trackedIDs.isEmpty)
    }
    @Test func tableHitsFollowAnimatedRowsAndStayInsideTheBody() throws {
        let columns: [UITableColumn] = [
            .init("name", "Name", sortable: true),
            .init("score", "Score", trailing: true, monospaced: true, sortable: true),
        ]
        let rows = [
            UITableRow("a", ["Alex", "92"]), UITableRow("b", ["Bea", "87"]),
            UITableRow("c", ["Chris", "78"]),
        ]
        var list = DisplayList(width: 400, height: 180)
        let viewport = Rect(20, 20, 360, 100)
        UITable.draw(
            columns: columns, rows: rows, in: viewport, scroll: 15, selectedID: "b",
            sortColumn: "score", descending: true,
            positions: ["a": 50, "b": 0, "c": 70], rowAction: .choose, sortAction: .sort, valuePrefix: "row.",
            into: &list)
        let header = try #require(list.hits.first { $0.value == "row.score" })
        #expect(header.accessibility.label == "Sort by Score, descending")
        let body = Rect(20, 52, 360, 68)
        for hit in list.hits where hit.action == .choose {
            #expect(hit.rect == hit.rect.clipped(to: body))
        }
        let selected = try #require(list.hits.first { $0.value == "row.b" })
        #expect(selected.rect.y == 52 && selected.rect.height == 21)
        #expect(selected.accessibility.label == "Name: Bea, Score: 87, selected")
        #expect(list.hit(x: 30, y: 54)?.value == "row.b")
        #expect(list.hit(x: 30, y: 30)?.value == "row.name")
        #expect(
            list.commands.contains {
                if case .fill(_, let ink) = $0 { return ink.role == .opaquePanel }
                return false
            })
    }
    @Test(arguments: ColorTheme.allCases)
    func movingRowBackingsStayOpaqueOnGlassWithoutChangingTheirPalette(theme: ColorTheme) {
        var appearance = Appearance()
        appearance.selectTheme(theme)
        appearance.glass = true
        let backing = appearance.resolve(.opaquePanel, reduceTransparency: false)
        let panel = appearance.theme.resolve(.panel)
        #expect(
            backing.a == 1 && backing.r == panel.r && backing.g == panel.g && backing.b == panel.b)
    }
    @Test func staticTableAndEmptyStateDoNotSwallowPointerActions() throws {
        var list = DisplayList(width: 400, height: 300)
        list.hits.append(HitRegion(Rect(0, 0, 400, 300), .focusPane, "inspector"))
        UITable.draw(
            columns: [.init("key", "Property"), .init("value", "Value")],
            rows: [.init("cpu", ["CPU", "27%"])],
            in: Rect(0, 0, 400, 50), header: false, into: &list)
        #expect(list.hits.contains { $0.value == "Property: CPU, Value: 27%" })
        #expect(list.hit(x: 20, y: 20)?.value == "inspector")
        UIControls.emptyState(
            "No matching resources", detail: "Try another search.", in: Rect(0, 60, 400, 240),
            actionTitle: "Clear search", action: .clearResourceSearch, into: &list)
        let clear = try #require(list.hits.first { $0.action == .clearResourceSearch })
        #expect(list.hit(x: clear.rect.x + 5, y: clear.rect.y + 5)?.action == .clearResourceSearch)
        #expect(list.hit(x: 10, y: 90)?.value == "inspector")
    }
    @Test func gallerySortsNumbersAndPreservesSelectionIdentity() {
        var state = UILibraryState()
        #expect(UILibrary.tableRows(state).map(\.id) == ["r0", "r1", "r2", "r3", "r4"])
        state.tableSelection = "r1"
        state.activate(HitRegion(.init(0, 0, 1, 1), .sort, "table.score"))
        #expect(UILibrary.tableRows(state).map(\.id) == ["r4", "r2", "r1", "r0", "r3"])
        state.activate(HitRegion(.init(0, 0, 1, 1), .sort, "table.score"))
        #expect(UILibrary.tableRows(state).first?.id == "r3" && state.tableSelection == "r1")
        state.activate(HitRegion(.init(0, 0, 1, 1), .reset, "empty.clear"))
        #expect(state.emptySearchCleared)
    }
    @Test func treeSearchMatchesAllWordsAcrossTitleAndContentsWithAncestors() {
        let root = ResourceNode(id: "root", title: "Workspace", content: .workspace)
        let note = ResourceNode(
            id: "note", parentID: "root", title: "Café plans", content: .note(body: "Launch review")
        )
        let other = ResourceNode(
            id: "other", parentID: "root", title: "Launch", content: .note(body: "Other"))
        let snapshot = WorkspaceSnapshot(nodes: [root, note, other])
        var state = CanvasState()
        state.query = "review cafe"
        #expect(
            WorkspaceLayout().rows(snapshot: snapshot, state: state).map { $0.0.id } == [
                "root", "note",
            ])
        state.query = "cafe missing"
        #expect(WorkspaceLayout().rows(snapshot: snapshot, state: state).isEmpty)
    }
    @Test func deeplyNestedAndPartiallyScrolledTreeTargetsCannotEscapeTheirPane() throws {
        var nodes = [ResourceNode(id: "root", title: "Workspace", content: .workspace)]
        for i in 0..<30 {
            nodes.append(
                ResourceNode(
                    id: "n\(i)", parentID: i == 0 ? "root" : "n\(i-1)", title: "Resource \(i)",
                    content: .folder))
        }
        var state = CanvasState()
        state.sidebar = false
        state.expanded = Set(nodes.map(\.id))
        state.treeScroll = 355.5
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        for width in [160.0, 400, 900] {
            let list = WorkspaceLayout().draw(
                snapshot: .init(nodes: nodes), state: state, width: width, height: 300, frames: [:])
            let pane = try #require(list.hits.first { $0.action == .focusPane })
            let targets = list.hits.filter { $0.action == .select || $0.action == .expand }
            #expect(!targets.isEmpty)
            for hit in targets { #expect(hit.rect == hit.rect.clipped(to: pane.rect)) }
        }
    }
    @Test func treeAnimatedPaintAndHitPositionsAgree() throws {
        let nodes = (0..<3).map {
            ResourceNode(id: "r\($0)", title: "Resource \($0)", content: .note(body: ""))
        }
        var state = CanvasState()
        state.sidebar = false
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        state.treeRowPositions = ["r0": 12.25, "r1": 56.5, "r2": 56.5]
        let list = WorkspaceLayout().draw(
            snapshot: .init(nodes: nodes), state: state, width: 600, height: 400, frames: [:])
        let rows = list.hits.filter { $0.action == .select }
        #expect(rows.map(\.value) == ["r0", "r2"])
        let first = try #require(rows.first), last = try #require(rows.last)
        #expect(last.rect.y - first.rect.y == 44.25)
        let labels = try [("Resource 0", first), ("Resource 2", last)].map { title, hit in
            let label = try #require(
                list.commands.compactMap { command -> Rect? in
                    guard case .text(let rect, title, _, _, _) = command else { return nil }
                    return rect
                }.first)
            #expect(hit.rect.contains(label))
            #expect(list.hit(x: label.x + 1, y: label.y + label.height / 2)?.value == hit.value)
            return label
        }
        #expect(labels[1].y - labels[0].y == last.rect.y - first.rect.y)
    }
}
