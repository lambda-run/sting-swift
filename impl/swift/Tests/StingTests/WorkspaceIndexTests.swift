import Foundation
import Testing
import StingProtocol
import StingRender

struct WorkspaceIndexTests {
    @Test func indexMatchesSnapshotLookupsAndRollups() throws {
        var nodes = [
            ResourceNode(
                id: "root", title: "Root", content: .workspace, metrics: Metrics(memoryBytes: 10000)
            )
        ]
        for i in 0..<64 {
            let parent = i == 0 ? "root" : "n\((i-1)/3)"
            nodes.append(
                ResourceNode(
                    id: "n\(i)", parentID: parent, title: "Node \(i)",
                    content: i == 0
                        ? .machine(host: "localhost") : .message(role: .assistant, body: ""),
                    metrics: Metrics(
                        tokens: i, bytes: Int64(i * 8), cpuPercent: Double(i) / 10,
                        memoryBytes: i % 3 == 0 ? Int64(i * 7) : nil,
                        receiveBytesPerSecond: Double(i), sendBytesPerSecond: Double(i * 2))))
        }
        let snapshot = WorkspaceSnapshot(nodes: nodes), index = WorkspaceIndex(snapshot)
        for node in nodes {
            #expect(index.node(node.id) == node)
            #expect(index.children(of: node.id) == snapshot.children(of: node.id))
            #expect(index.ancestors(of: node.id) == snapshot.ancestors(of: node.id))
            #expect(index.aggregate(node.id) == snapshot.aggregate(node.id))
        }
        #expect(index.localIDs.count == 64)
        #expect(index.aggregate("root").memoryBytes == 10000)
    }
    @Test func deepTreeProjectionAndRollupDoNotRecurse() {
        let count = 10000
        var nodes = [ResourceNode(id: "root", title: "Root", content: .workspace)]
        for i in 0..<count {
            nodes.append(
                ResourceNode(
                    id: "n\(i)", parentID: i == 0 ? "root" : "n\(i-1)", title: "Node",
                    content: .note(body: ""), metrics: Metrics(tokens: 1)))
        }
        let snapshot = WorkspaceSnapshot(nodes: nodes), index = WorkspaceIndex(snapshot)
        var state = CanvasState()
        state.expanded = Set(nodes.map(\.id))
        let rows = WorkspaceLayout().rows(snapshot: snapshot, state: state, index: index)
        #expect(rows.count == count + 1)
        #expect(index.aggregate("root").tokens == count)
        #expect(rows.last?.1 == count)
    }
    @Test func filteringKeepsParentsAndProjectionKeyTracksOnlyStructuralInputs() {
        let snapshot = WorkspaceSnapshot(nodes: [
            .init(id: "r", title: "Root", content: .workspace),
            .init(id: "p", parentID: "r", title: "Parent", content: .folder),
            .init(id: "n", parentID: "p", title: "Needle", content: .note(body: "")),
        ])
        var state = CanvasState()
        state.query = "Needle"
        let rows = WorkspaceLayout().rows(
            snapshot: snapshot, state: state, index: WorkspaceIndex(snapshot))
        #expect(rows.map { $0.0.id } == ["r", "p", "n"])
        let key = TreeProjectionKey(revision: 1, state: state)
        state.treeScroll = 100
        state.selectedID = "n"
        #expect(key == TreeProjectionKey(revision: 1, state: state))
        state.collapsed.insert("p")
        #expect(key != TreeProjectionKey(revision: 1, state: state))
        #expect(key != TreeProjectionKey(revision: 2, state: state))
    }
    @Test func aliasesAreHiddenFromSettingsWithoutLosingLegacyBindings() throws {
        let registry = try CommandRegistry(
            definitions: CommandRegistry.catalog,
            keymap: .init(bindings: ["theme.glass": "cmd+ctrl+g"]))
        let visible = registry.definitions.filter { $0.aliasFor == nil }
        #expect(!visible.contains { $0.id == .themeGlass || $0.id == .keymap })
        #expect(
            visible.contains { $0.id == .styleGlass } && visible.contains { $0.id == .settings })
        #expect(registry.resolve("cmd+ctrl+g", scope: .global) == .themeGlass)
        #expect(registry.resolve("cmd+alt+k", scope: .global) == .keymap)
        #expect(CommandFocusPolicy.allows(.glassBlur, in: .textInput))
        #expect(CommandFocusPolicy.allows(.glassOpacityIncrease, in: .dialog))
        #expect(!CommandFocusPolicy.allows(.remove, in: .textInput))
    }
    @Test func tintedArtworkFitsWithoutStretching() {
        let frame = Rect(20, 30, 160, 50), fitted = frame.fitting(aspectRatio: 4)
        #expect(fitted.width == 160 && fitted.height == 40)
        #expect(fitted.x == 20 && fitted.y == 35)
        #expect(frame.fitting(aspectRatio: 0).width == 0)
    }
}
