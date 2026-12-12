import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingRender

struct DirectoryWatchingTests {
    private func waitFor(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !(await condition()) {
            guard ContinuousClock.now < deadline else {
                Issue.record("Directory change was not reflected in the workspace")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    @Test func movingFolderUpAndUndoPreserveLoadedChildrenLinksAndWatches() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("parent/moving")
        let destination = root.appendingPathComponent("moving")
        let inner = source.appendingPathComponent("inner")
        try manager.createDirectory(at: inner, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        try Data("keep".utf8).write(to: inner.appendingPathComponent("file.txt"))
        let engine = try WorkspaceEngine()
        let project = try #require(try await engine.send(.create(
            parentID: nil, title: "Project", content: .project(path: root.path))))
        func child(_ id: String) async throws -> ResourceNode {
            try await engine.discover(id)
            return try #require(await engine.snapshot().children(of: id).first)
        }
        let parent = try await child(project)
        let moving = try await child(parent.id)
        let nested = try await child(moving.id)
        let file = try await child(nested.id)
        let chat = try #require(try await engine.send(.create(
            parentID: file.id, title: "Keep", content: .conversation)))
        let workspace = try #require(try await engine.send(.create(
            parentID: nil, title: "Links", content: .workspace)))
        let link = try #require(try await engine.send(.linkFolder(sourceID: moving.id, workspaceID: workspace)))

        let index = WorkspaceIndex(await engine.snapshot())
        let move = try #require(ResourceDrop.moveUp(moving, in: index))
        #expect(move.folderID == project)
        #expect(try await engine.send(.transferFiles(move)) == moving.id)
        #expect(!manager.fileExists(atPath: source.path))
        let movedFile = destination.appendingPathComponent("inner/file.txt")
        #expect(try String(contentsOf: movedFile, encoding: .utf8) == "keep")
        try await engine.discover(project)
        try await engine.discover(parent.id)
        let moved = await engine.snapshot()
        #expect(moved.node(moving.id)?.parentID == project)
        #expect(moved.node(moving.id)?.content == .directory(path: destination.path))
        #expect(moved.node(link)?.content == .project(path: destination.path))
        #expect(moved.node(nested.id)?.content == .directory(path: destination.appendingPathComponent("inner").path))
        #expect(moved.node(file.id)?.content.diskPath == movedFile.path)
        #expect(moved.node(chat)?.parentID == file.id)
        try Data().write(to: destination.appendingPathComponent("inner/added.txt"))
        try await waitFor {
            await engine.snapshot().children(of: nested.id).contains { $0.title == "added.txt" }
        }

        try manager.createDirectory(at: source, withIntermediateDirectories: false)
        await #expect(throws: WorkspaceError.self) { try await engine.send(.undo) }
        try manager.removeItem(at: source)
        #expect(try await engine.send(.undo) == moving.id)
        try await engine.discover(parent.id)
        try await engine.discover(nested.id)
        let restored = await engine.snapshot()
        #expect(restored.node(moving.id)?.parentID == parent.id)
        #expect(restored.node(link)?.content == .project(path: source.path))
        #expect(restored.node(file.id)?.content.diskPath == inner.appendingPathComponent("file.txt").path)
        #expect(restored.node(chat)?.parentID == file.id)
        #expect(manager.fileExists(atPath: inner.appendingPathComponent("added.txt").path))
        #expect(!manager.fileExists(atPath: destination.path))
        await engine.shutdown()
    }

    @Test func externalChangesRefreshNestedListingsAndPreserveChats() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nested = root.appendingPathComponent("nested")
        let moved = root.appendingPathExtension("moved")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: moved)
        }
        let engine = try WorkspaceEngine()
        do {
            let machine = try #require(await engine.snapshot().localMachine)
            let id = try #require(try await engine.send(.create(parentID: machine.id,
                title: "Watched", content: .directory(path: root.path))))
            try await engine.discover(id)
            let child = try #require(await engine.snapshot().children(of: id).first)
            try await engine.discover(child.id)
            let chat = try #require(try await engine.send(.create(parentID: child.id,
                title: "Keep this chat", content: .conversation)))
            let original = nested.appendingPathComponent("before.txt")
            try Data("hello".utf8).write(to: original)
            try await waitFor {
                await engine.snapshot().children(of: child.id).contains { $0.title == "before.txt" }
            }
            try FileManager.default.moveItem(at: original, to: nested.appendingPathComponent("after.txt"))
            try await waitFor {
                let names = await engine.snapshot().children(of: child.id).map(\.title)
                return names.contains("after.txt") && !names.contains("before.txt")
            }
            // Deleting a loaded subtree must also remove its cached descendants.
            try FileManager.default.removeItem(at: nested)
            try await waitFor { await engine.snapshot().node(child.id) == nil }
            let snapshot = await engine.snapshot()
            #expect(snapshot.node(chat)?.parentID == id)
            #expect(!snapshot.nodes.contains { $0.title == "after.txt" })
            let added = root.appendingPathComponent("new.txt")
            try Data().write(to: added)
            try await waitFor {
                await engine.snapshot().children(of: id).contains { $0.title == "new.txt" }
            }
            try FileManager.default.moveItem(at: root, to: moved)
            try await waitFor {
                !(await engine.snapshot().children(of: id).contains { $0.title == "new.txt" })
            }
            #expect(await engine.snapshot().node(chat) != nil)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data().write(to: root.appendingPathComponent("returned.txt"))
            try await waitFor {
                await engine.snapshot().children(of: id).contains { $0.title == "returned.txt" }
            }
        } catch {
            await engine.shutdown()
            throw error
        }
        await engine.shutdown()
    }

    @Test func restartRefreshesStaleDirectoriesAndResumesWatching() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = folder.appendingPathComponent("old.txt")
        try Data().write(to: old)
        let stateFile = root.appendingPathComponent("workspace.json")
        let first = try WorkspaceEngine(file: stateFile)
        let machine = try #require(await first.snapshot().localMachine)
        let id = try #require(try await first.send(.create(parentID: machine.id,
            title: "Watched", content: .directory(path: folder.path))))
        try await first.discover(id)
        await first.shutdown()
        try FileManager.default.removeItem(at: old)
        let engine = try WorkspaceEngine(file: stateFile)
        await engine.startMonitoring()
        do {
            try await waitFor { await engine.snapshot().children(of: id).isEmpty }
            try Data().write(to: folder.appendingPathComponent("new.txt"))
            try await waitFor {
                await engine.snapshot().children(of: id).contains { $0.title == "new.txt" }
            }
        } catch {
            await engine.shutdown()
            throw error
        }
        await engine.shutdown()
        let stopped = await engine.snapshot()
        try Data().write(to: folder.appendingPathComponent("after-shutdown.txt"))
        try await Task.sleep(for: .milliseconds(250))
        #expect(await engine.snapshot().revision == stopped.revision)
    }
}
