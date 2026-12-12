import Foundation
import Testing
import StingProtocol
import StingRender

struct ResourceSortAndInspectorTests {
    private var snapshot: WorkspaceSnapshot {
        let root = ResourceNode(id: "root", title: "Workspace", content: .workspace)
        let group = ResourceNode(
            id: "group", parentID: "root", title: "Resource 10", content: .folder)
        var first = ResourceNode(
            id: "first", parentID: "root", title: "Resource 2", content: .note(body: ""))
        var tied = ResourceNode(
            id: "tied", parentID: "root", title: "Resource 2", content: .note(body: ""))
        var large = ResourceNode(
            id: "large", parentID: "root", title: "Resource 30", content: .note(body: ""))
        let child = ResourceNode(
            id: "child", parentID: "group", title: "Nested resource", content: .note(body: ""))
        first.metrics.tokens = 12
        tied.metrics.tokens = 12
        large.metrics.tokens = 101
        return WorkspaceSnapshot(nodes: [root, group, first, tied, large, child])
    }
    @Test func nameSortIsNaturalStableAndKeepsChildrenWithTheirParents() {
        var state = CanvasState()
        state.expanded = ["group"]
        state.resourceSortField = .name
        let before = snapshot
        #expect(
            WorkspaceLayout().rows(snapshot: before, state: state).map { $0.0.id } == [
                "root", "first", "tied", "group", "child", "large",
            ])
        state.sortDescending = true
        #expect(
            WorkspaceLayout().rows(snapshot: before, state: state).map { $0.0.id } == [
                "root", "large", "group", "child", "first", "tied",
            ])
        state.resourceSortField = .source
        #expect(
            WorkspaceLayout().rows(snapshot: before, state: state).map { $0.0.id } == [
                "root", "group", "child", "first", "tied", "large",
            ])
        #expect(before.nodes.map(\.id) == snapshot.nodes.map(\.id))
    }
    @Test func metricsSortNumericallyWithStableTiesAndMissingValuesLastInBothDirections() {
        var state = CanvasState()
        state.resourceSortField = .metric(.tokens)
        #expect(
            WorkspaceLayout().rows(snapshot: snapshot, state: state).map { $0.0.id } == [
                "root", "large", "first", "tied", "group",
            ])
        state.sortDescending = false
        #expect(
            WorkspaceLayout().rows(snapshot: snapshot, state: state).map { $0.0.id } == [
                "root", "first", "tied", "large", "group",
            ])
        state.resourceSortField = .metric(.status)
        #expect(!state.sortDescending && !state.sortByName && state.sortColumn == .status)
        state.resourceSortField = .name
        #expect(!state.sortDescending && state.sortByName && state.sortColumn == nil)
    }
    @Test func projectionCacheSeparatesEveryOrderingState() {
        var state = CanvasState()
        let source = TreeProjectionKey(revision: 1, state: state)
        state.resourceSortField = .name
        let name = TreeProjectionKey(revision: 1, state: state)
        #expect(source != name)
        state.sortDescending = true
        #expect(name != TreeProjectionKey(revision: 1, state: state))
        state.resourceSortField = .metric(.tokens)
        #expect(source != TreeProjectionKey(revision: 1, state: state))
    }
    @Test(arguments: [160.0, 240, 400, 800])
    func resourceRowsUseTheFullViewportWithoutASortingToolbar(width: Double) throws {
        let rect = Rect(20, 60, width, 240),
            layout = ResourceListLayout(in: Rect(20, 60, width, 240))
        #expect(layout.body == rect)
        var state = CanvasState()
        state.sidebar = false
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        let list = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: width, height: 500, frames: [:])
        #expect(
            !list.hits.contains {
                $0.action == .resourceSort || $0.action == .resourceSortDirection
            })
        #expect(list.hits.contains { $0.action == .select && $0.value == "root" })
    }
    private func measuredNode() -> ResourceNode {
        var node = ResourceNode(
            id: "file", title: "Routing evidence",
            content: .textFile(
                path: "/tmp/Project `notes`/[café]/日本語/routing_report_with_a_long_name.txt",
                body: ""), status: .complete)
        node.metrics = Metrics(
            tokens: 3256, tokensPerSecond: 21.5, bytes: 4096, cpuPercent: 18,
            memoryBytes: 64 * 1024 * 1024, processCount: 7, portCount: 3,
            receiveBytesPerSecond: 2048, sendBytesPerSecond: 512)
        return node
    }
    @Test func inspectorMeasuresLiteralLocationAndKeepsExactCopyPayload() throws {
        let node = measuredNode(), index = WorkspaceIndex(.init(nodes: [measuredNode()]))
        let content = ResourceInspectorContent(key: .init(node: node, index: index, width: 180))
        #expect(content.rows.count == 10)
        #expect(content.locationLines.map(\.text).joined() == node.filePath)
        #expect(content.locationLines.count > 1)
        let geometry = ResourceInspectorLayout(
            in: Rect(10, 30, 180, 220), contentHeight: content.height)
        #expect(geometry.overflows && geometry.body.height == 118)
        let end = geometry.clampedScroll(.greatestFiniteMagnitude)
        #expect(end == content.height - geometry.body.height)
        #expect(geometry.clampedScroll(-10) == 0 && geometry.clampedScroll(.nan) == 0)
        var list = DisplayList(width: 220, height: 300)
        let locationTop = Double(content.rows.count) * 38
        content.draw(in: geometry.body, scroll: locationTop, paneID: "inspector", into: &list)
        let copy = try #require(list.hits.first { $0.action == .copyText })
        #expect(copy.value == node.filePath && copy.accessibility.label == "Copy resource location")
        #expect(copy.rect == copy.rect.clipped(to: geometry.body))
        #expect(list.textDocuments.first?.id == "inspector:file:location")
        #expect(!list.hits.contains { $0.action == .openLink })
    }
    @Test func inspectorScrollClipsPropertiesAndKeepsControlsOutsideTheBody() {
        let node = measuredNode(), index = WorkspaceIndex(.init(nodes: [measuredNode()]))
        let content = ResourceInspectorContent(key: .init(node: node, index: index, width: 280))
        let geometry = ResourceInspectorLayout(
            in: Rect(20, 50, 280, 200), contentHeight: content.height)
        for scroll in [0.0, 25, geometry.clampedScroll(.greatestFiniteMagnitude)] {
            var list = DisplayList(width: 400, height: 350)
            content.draw(in: geometry.body, scroll: scroll, paneID: "inspector", into: &list)
            for hit in list.hits { #expect(hit.rect == hit.rect.clipped(to: geometry.body)) }
            geometry.drawScrollControls(scroll: scroll, paneID: "inspector", into: &list)
            for hit in list.hits where [.inspectorUp, .inspectorDown].contains(hit.action) {
                #expect(hit.rect == hit.rect.clipped(to: geometry.footer))
            }
            if scroll == 0 { #expect(!list.hits.contains { $0.action == .inspectorUp }) }
            if scroll == geometry.clampedScroll(.greatestFiniteMagnitude) {
                #expect(!list.hits.contains { $0.action == .inspectorDown })
            }
        }
    }
    @Test func inspectorMeasurementKeyChangesWithSelectionWidthAndMeasuredValues() {
        var node = measuredNode(), index = WorkspaceIndex(.init(nodes: [measuredNode()]))
        let key = ResourceInspectorContent.Key(node: node, index: index, width: 280)
        #expect(key != .init(node: node, index: index, width: 180))
        node.metrics.tokens = 42
        index = WorkspaceIndex(.init(nodes: [node]))
        #expect(key != .init(node: node, index: index, width: 280))
        node.id = "another"
        index = WorkspaceIndex(.init(nodes: [node]))
        #expect(key != .init(node: node, index: index, width: 280))
    }
}
