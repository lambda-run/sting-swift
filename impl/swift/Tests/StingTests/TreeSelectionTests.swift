import Foundation
import Testing
import StingProtocol
import StingRender
import StingRuntime
import StingProviders

struct TreeSelectionTests {
    @Test func toggleRangeAndPruneKeepFocusSeparateFromSelection() {
        let visible = ["a", "b", "c", "d", "e"]
        var selection = TreeSelection()
        selection.replace("b")
        selection.select("d", gesture: .toggle, visible: visible)
        #expect(selection.ids == ["b", "d"] && selection.focus == "d")
        selection.select("b", gesture: .extend, visible: visible)
        #expect(selection.ids == ["b", "c", "d"] && selection.anchor == "d")
        selection.select("e", gesture: .extend, visible: visible)
        #expect(selection.ids == ["d", "e"])
        selection.retain(["a", "b", "c", "d"])
        #expect(selection.focus == "d" && selection.ids == ["d"])
        selection.selectAll(visible)
        #expect(selection.ids.count == 5 && selection.focus == "d")
        selection.replace(nil)
        #expect(selection.ids.isEmpty && selection.focus == nil)
    }
    @Test func rangeFollowsDisplayedOrderAndHandlesHiddenAnchor() {
        var selection = TreeSelection()
        selection.replace("a")
        selection.select("c", gesture: .extend, visible: ["a", "d", "c", "b"])
        #expect(selection.ids == ["a", "d", "c"])
        selection.select("b", gesture: .extend, visible: ["b", "c"])
        #expect(selection.ids == ["b"] && selection.anchor == "b")
    }
    @Test func visualRowsRetainsAnchorUntilEscapeAndDoesNotChangeNormalSelection() {
        var selection = TreeSelection()
        selection.replace("b")
        selection.toggleVisualRows()
        selection.select("d", gesture: .extend, visible: ["a", "b", "c", "d"])
        #expect(selection.visualRows && selection.ids == ["b", "c", "d"])
        selection.select("c", gesture: .extend, visible: ["a", "b", "c", "d"])
        #expect(selection.ids == ["b", "c"])
        selection.toggleVisualRows()
        #expect(!selection.visualRows && selection.ids == ["c"])
    }
    @Test func groupMovePreservesBranchesAndUndoesAsOneOperation() async throws {
        let engine = try WorkspaceEngine()
        let a = try #require(
            await engine.send(.create(parentID: nil, title: "A", content: .folder)))
        let b = try #require(await engine.send(.create(parentID: a, title: "B", content: .folder)))
        let c = try #require(
            await engine.send(.create(parentID: nil, title: "C", content: .folder)))
        let target = try #require(
            await engine.send(.create(parentID: nil, title: "Target", content: .folder)))
        try await engine.send(.moveMany(ids: [a, b, c], parentID: target))
        var snapshot = await engine.snapshot()
        #expect(
            snapshot.node(a)?.parentID == target && snapshot.node(b)?.parentID == a
                && snapshot.node(c)?.parentID == target)
        try await engine.send(.undo)
        snapshot = await engine.snapshot()
        #expect(
            snapshot.node(a)?.parentID == nil && snapshot.node(b)?.parentID == a
                && snapshot.node(c)?.parentID == nil)
        await #expect(throws: WorkspaceError.self) {
            try await engine.send(.moveMany(ids: [c, a], parentID: b))
        }
        snapshot = await engine.snapshot()
        #expect(snapshot.node(c)?.parentID == nil && snapshot.node(a)?.parentID == nil)
    }
    @Test func insecureSocketDirectoryIsNeverReused() throws {
        let directory = URL(fileURLWithPath: "/tmp").appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let options = try SSHCommandProvider.connectionOptions(directory: directory)
        #expect(options.contains("ControlMaster=auto") && options.contains("ControlPersist=60"))
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o777], ofItemAtPath: directory.path)
        #expect(throws: WorkspaceError.self) {
            try SSHCommandProvider.connectionOptions(directory: directory)
        }
    }
}
