import Foundation
import Testing
import StingProtocol
@testable import StingRuntime

struct MultiDeleteTests {
    @Test func groupUndoRestoresExportedConversationsToo() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try WorkspaceEngine(file: directory.appendingPathComponent("workspace.json"))
        let a = try #require(
            await engine.send(.create(parentID: nil, title: "A", content: .conversation)))
        let b = try #require(
            await engine.send(.create(parentID: nil, title: "B", content: .conversation)))
        try await engine.send(.send(parentID: a, text: "Keep A"))
        try await engine.send(.send(parentID: b, text: "Keep B"))
        let before = await engine.snapshot()
        try await engine.send(.removeMany(ids: [a, b]))
        #expect(await engine.lastError() == nil)
        try await engine.send(.undo)
        #expect(await engine.lastError() == nil)
        let after = await engine.snapshot()
        #expect(after.nodes.map(\.id) == before.nodes.map(\.id))
        let index = directory.appendingPathComponent("conversations/index.json")
        let data = try JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any]
        let entries = data?["conversations"] as? [String: Any]
        #expect(entries?[a] != nil && entries?[b] != nil)
    }
    @Test func confirmationCountsTheGroupAndOverlappingBranchesOnce() throws {
        let parent = ResourceNode(id: "a", title: "Chat", content: .conversation)
        let child = ResourceNode(
            id: "b", parentID: "a", title: "Message", content: .message(role: .user, body: "Hello"))
        let reply = ResourceNode(
            id: "c", parentID: "b", title: "Reply", content: .message(role: .assistant, body: "Hi"))
        let other = ResourceNode(id: "d", title: "Command", content: .process(command: "ls"))
        let snapshot = WorkspaceSnapshot(nodes: [parent, child, reply, other])
        let plan = try RemovalSelection(ids: ["a", "b", "d", "a"], snapshot: snapshot)
        #expect(plan.selectedIDs.count == 3 && plan.roots.map(\.id) == ["a", "d"])
        #expect(plan.removedIDs == ["a", "b", "c", "d"])
        let prompt = RemovalPrompt(selection: plan, snapshot: snapshot)
        #expect(prompt.title == "Remove 3 items?")
        #expect(prompt.itemTitle == "3 selected items" && prompt.itemDetail.contains("4 total"))
        #expect(prompt.action == "Delete 4 items")
    }
    @Test func oneWireCommandDeletesWholeSelectionAndOneUndoRestoresOrder() async throws {
        let engine = try WorkspaceEngine(), session = DaemonSession(engine: engine)
        var ids: [String] = []
        for i in 0..<5 {
            ids.append(
                try #require(
                    await engine.send(
                        .create(
                            parentID: nil, title: "Message \(i)",
                            content: .message(role: .user, body: "Text")))))
        }
        let child = try #require(
            await engine.send(
                .create(
                    parentID: ids[0], title: "Reply",
                    content: .message(role: .assistant, body: "Reply"))))
        let before = await engine.snapshot()
        let request = WireRequest(
            id: "group", command: .removeMany(ids: [ids[0], child, ids[2], ids[3]]))
        let reply = await session.handle(
            try WireCodec.decoder().decode(
                WireRequest.self, from: WireCodec.encoder().encode(request)))
        #expect(reply.error == nil)
        let removed = await engine.snapshot()
        #expect(removed.revision == before.revision + 1)
        #expect(
            !removed.nodes.contains(where: { [ids[0], child, ids[2], ids[3]].contains($0.id) }))
        #expect(removed.node(ids[1]) != nil && removed.node(ids[4]) != nil)
        try await engine.send(.undo)
        let restored = await engine.snapshot()
        #expect(restored.nodes.map(\.id) == before.nodes.map(\.id))
        #expect(restored.node(child)?.parentID == ids[0])
    }
    @Test func invalidAndRemoteSelectionsDoNotPartiallyDelete() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: path)
        let engine = try WorkspaceEngine()
        let local = try #require(
            await engine.send(
                .create(parentID: nil, title: "Local", content: .artifact(path: path.path))))
        let host = try #require(
            await engine.send(
                .create(parentID: nil, title: "Remote", content: .machine(host: "server"))))
        let remote = try #require(
            await engine.send(
                .create(parentID: host, title: "Remote file", content: .artifact(path: path.path))))
        await #expect(throws: WorkspaceError.self) {
            try await engine.send(.removeMany(ids: [local, "missing"]))
        }
        await #expect(throws: WorkspaceError.self) {
            try await engine.send(.removeMany(ids: [local, remote]))
        }
        #expect(FileManager.default.fileExists(atPath: path.path))
        #expect(await engine.snapshot().node(local) != nil)
        #expect(await engine.snapshot().node(remote) != nil)
    }
    @Test func aliasedAndNestedFilesGoToTrashOnceAndUndoTogether() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let child = folder.appendingPathComponent("child.txt")
        try Data("original".utf8).write(to: child)
        let engine = try WorkspaceEngine()
        let parentID = try #require(
            await engine.send(
                .create(parentID: nil, title: "Folder", content: .directory(path: folder.path))))
        let childID = try #require(
            await engine.send(
                .create(
                    parentID: nil, title: "File projection", content: .artifact(path: child.path))))
        let aliasID = try #require(
            await engine.send(
                .create(parentID: nil, title: "Alias", content: .artifact(path: child.path))))
        let ids = [parentID, childID, aliasID]
        let plan = try RemovalSelection(ids: ids, snapshot: await engine.snapshot())
        #expect(plan.filePaths == [folder.path])
        try await engine.send(.removeMany(ids: ids))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        try await engine.send(.undo)
        #expect(try String(contentsOf: child, encoding: .utf8) == "original")
        for id in ids { #expect(await engine.snapshot().node(id) != nil) }
    }
    @Test func failedSecondTrashMoveRollsBackFirstFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("one"),
            second = directory.appendingPathComponent("two")
        try Data("one".utf8).write(to: first)
        try Data("two".utf8).write(to: second)
        #expect(throws: WorkspaceError.self) {
            try LocalTrash.moveAll([first, second]) { source in
                if source == second { throw WorkspaceError.invalid("Injected failure") }
                return try LocalTrash.move(source)
            }
        }
        #expect(try String(contentsOf: first, encoding: .utf8) == "one")
        #expect(try String(contentsOf: second, encoding: .utf8) == "two")
    }
}
