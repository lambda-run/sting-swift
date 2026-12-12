import Foundation
import Testing
import StingProtocol
import StingProviders
@testable import StingRuntime

struct WorkspaceHistoryTests {
    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var workspace: URL { root.appendingPathComponent("workspace.json") }
        var source: URL { root.appendingPathComponent("sample.txt") }
        var folder: URL { root.appendingPathComponent("folder") }
        var destination: URL { folder.appendingPathComponent("sample.txt") }
        init() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("original".utf8).write(to: source)
        }
        func clean() { try? FileManager.default.removeItem(at: root) }
        func setup(_ engine: WorkspaceEngine) async throws -> (String, String) {
            let id = try #require(await engine.send(.create(
                parentID: nil, title: "Sample", content: .artifact(path: source.path))))
            let target = try #require(await engine.send(.create(
                parentID: nil, title: "Target", content: .directory(path: folder.path))))
            return (id, target)
        }
        func interrupt(_ effect: DiskIntent.Effect) throws {
            let data = try Data(contentsOf: workspace)
            let snapshot = try WireCodec.decoder().decode(WorkspaceSnapshot.self, from: data)
            var journal = try WorkspaceCheckpoint.journal(from: data)
            journal.pending = DiskIntent(effect: effect, direction: .original, origin: .model)
            try WorkspaceCheckpoint(snapshot: snapshot, journal: journal).write(to: workspace)
        }
    }

    @Test func agentAttributionAndSelectiveUndoSurviveRestart() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let engine = try WorkspaceEngine(file: f.workspace)
        let root = try #require(await engine.snapshot().primaryWorkspace?.id)
        let id = try #require(await engine.send(.create(parentID: root, title: "First", content: .note(body: ""))))
        let other = try #require(await engine.send(.create(parentID: root, title: "Other", content: .note(body: ""))))
        let registry = try await engine.actionRegistry(authorize: { _, _, _ in true })
        let call = ActionCall(id: "rename-note", name: "resource_rename",
                              arguments: ["resourceID": .string(id), "title": .string("Edited")])
        let result = await registry.invoke(call, context: ActionContext(workspaceID: root, origin: .model))
        #expect(!result.isError)
        let agent = try #require(await engine.snapshot().changeHistory?.first)
        #expect(agent.author == "Agent")
        try await engine.send(.rename(id: other, title: "Independent"))
        await engine.shutdown()

        let restored = try WorkspaceEngine(file: f.workspace)
        let rows = try #require(await restored.snapshot().changeHistory)
        #expect(rows.first?.author == "You")
        #expect(rows.dropFirst().first == agent)
        try await restored.send(.undoChange(id: agent.id))
        #expect(await restored.snapshot().node(id)?.title == "First")
        #expect(await restored.snapshot().node(other)?.title == "Independent")
        await #expect(throws: WorkspaceError.self) { _ = try await restored.send(.undoChange(id: agent.id)) }
        await restored.shutdown()

        let reopened = try WorkspaceEngine(file: f.workspace)
        try await reopened.send(.redoChange(id: agent.id))
        #expect(await reopened.snapshot().node(id)?.title == "Edited")
        try await reopened.send(.rename(id: id, title: "Later"))
        await #expect(throws: WorkspaceError.self) { _ = try await reopened.send(.undoChange(id: agent.id)) }
        try await reopened.send(.undo)
        try await reopened.send(.rename(id: id, title: "New branch"))
        await #expect(throws: WorkspaceError.self) { _ = try await reopened.send(.redo) }
        await reopened.shutdown()
    }

    @Test func savesBeforeAMoveCanAllBeReplayedAfterRestart() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let engine = try WorkspaceEngine(file: f.workspace)
        let (id, target) = try await f.setup(engine)
        let doc = try #require(await engine.openDocument(id))
        _ = try await engine.saveDocument(doc, text: "text")
        let binary = try await engine.openBinary(id)
        _ = try await engine.saveBinary(binary, data: Data([1, 2, 3, 4]))
        try await engine.send(.transferFiles(.init(source: .resources([id]), folderID: target, copy: false)))
        for _ in 0..<3 { try await engine.send(.undo) }
        #expect(try Data(contentsOf: f.source) == Data("original".utf8))
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: f.workspace)
        for _ in 0..<3 { try await restored.send(.redoResource(id: id)) }
        #expect(try Data(contentsOf: f.destination) == Data([1, 2, 3, 4]))
        try await restored.send(.undo)
        try Data("external".utf8).write(to: f.source, options: .atomic)
        await #expect(throws: WorkspaceError.self) { _ = try await restored.send(.redo) }
        #expect(try Data(contentsOf: f.source) == Data("external".utf8))
        await restored.shutdown()
    }

    @Test func completedMoveBeforeCheckpointIsAdoptedOnlyOnce() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let engine = try WorkspaceEngine(file: f.workspace)
        let (id, target) = try await f.setup(engine)
        await engine.shutdown()
        let change = LocalFileChange(id: id, originalParent: nil, folderID: target,
            source: f.source, destination: f.destination, copy: false, sourceStamp: FileStamp.read(f.source.path))
        try f.interrupt(.transfer([change], undo: false))
        try FileManager.default.moveItem(at: f.source, to: f.destination)
        let recovered = try WorkspaceEngine(file: f.workspace)
        let state = await recovered.snapshot()
        #expect(state.recoveryNotice != nil)
        #expect(state.node(id)?.parentID == target)
        #expect(state.changeHistory?.first?.origin == .model)
        await recovered.shutdown()
        let next = try WorkspaceEngine(file: f.workspace)
        #expect(await next.snapshot().recoveryNotice == nil)
        #expect(await next.snapshot().changeHistory == state.changeHistory)
        try await next.send(.undo)
        #expect(try Data(contentsOf: f.source) == Data("original".utf8))
        await next.shutdown()
    }

    @Test(arguments: ["new", "original", "unrelated"])
    func interruptedSaveAdoptsOnlyExpectedBytes(_ contents: String) async throws {
        let f = try Fixture()
        defer { f.clean() }
        let engine = try WorkspaceEngine(file: f.workspace)
        let (id, _) = try await f.setup(engine)
        let doc = try #require(await engine.openDocument(id))
        let history = await engine.snapshot().changeHistory
        await engine.shutdown()
        try f.interrupt(.save(.document(doc, "new"), before: FileStamp.read(f.source.path)))
        try Data(contents.utf8).write(to: f.source, options: .atomic)
        let next = try WorkspaceEngine(file: f.workspace)
        #expect(try Data(contentsOf: f.source) == Data(contents.utf8))
        if contents == "new" {
            #expect(await next.snapshot().node(id)?.content.text == "new")
            try await next.send(.undo)
            #expect(try Data(contentsOf: f.source) == Data("original".utf8))
        } else {
            #expect(await next.snapshot().changeHistory == history)
            if contents == "unrelated" { #expect(await next.snapshot().recoveryNotice != nil) }
        }
        await next.shutdown()
    }

    @Test func deletionKeepsPrivateContentsOffTheWireAndRestoresPins() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let engine = try WorkspaceEngine(file: f.workspace)
        let chat = try #require(await engine.send(.create(parentID: nil, title: "Chat", content: .conversation)))
        let id = try #require(await engine.send(.create(parentID: chat, title: "Answer",
            content: .message(role: .assistant, body: "private-deleted-body"))))
        try await engine.send(.setChatPin(id: id, pinned: true))
        try await engine.send(.deleteMessage(id: id))
        let payload = try WireCodec.encoder().encode(await engine.snapshot())
        #expect(!String(decoding: payload, as: UTF8.self).contains("private-deleted-body"))
        await engine.shutdown()
        let next = try WorkspaceEngine(file: f.workspace)
        try await next.send(.undo)
        #expect(await next.snapshot().node(id)?.chatPin?.source == .user)
        try await next.send(.undo)
        #expect(await next.snapshot().node(id)?.chatPin == nil)
        try await next.send(.redo)
        try await next.send(.redo)
        #expect(await next.snapshot().node(id) == nil)
        await next.shutdown()
    }

    @Test func trashReplayAcrossRestartRejectsReplacements() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let engine = try WorkspaceEngine(file: f.workspace)
        let (id, _) = try await f.setup(engine)
        try await engine.send(.remove(id: id))
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: f.workspace)
        try await restored.send(.undo)
        #expect(try String(contentsOf: f.source, encoding: .utf8) == "original")
        await restored.shutdown()
        let next = try WorkspaceEngine(file: f.workspace)
        try await next.send(.redo)
        #expect(!FileManager.default.fileExists(atPath: f.source.path))
        try await next.send(.undo)
        try Data("replacement".utf8).write(to: f.source, options: .atomic)
        await #expect(throws: WorkspaceError.self) { _ = try await next.send(.redo) }
        #expect(try String(contentsOf: f.source, encoding: .utf8) == "replacement")
        await next.shutdown()
    }

    @Test func copyRedoRefusesCollisionAndRemainsRetryable() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let engine = try WorkspaceEngine(file: f.workspace)
        let (_, target) = try await f.setup(engine)
        let drop = LocalFileDrop(source: .files([f.source.path]), folderID: target, copy: true)
        let copy = try #require(await engine.send(.transferFiles(drop)))
        try await engine.send(.undo)
        await engine.shutdown()
        let next = try WorkspaceEngine(file: f.workspace)
        try Data("unrelated".utf8).write(to: f.destination)
        await #expect(throws: WorkspaceError.self) { _ = try await next.send(.redo) }
        #expect(try String(contentsOf: f.destination, encoding: .utf8) == "unrelated")
        try FileManager.default.removeItem(at: f.destination)
        try await next.send(.redo)
        #expect(await next.snapshot().node(copy)?.parentID == target)
        #expect(try Data(contentsOf: f.destination) == Data(contentsOf: f.source))
        try await next.send(.undo)
        #expect(!FileManager.default.fileExists(atPath: f.destination.path))
        await next.shutdown()
    }

    @Test func legacyWorkspaceAndUndoneCreationKeepTheirIdentity() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let old = try WorkspaceEngine()
        let snapshot = await old.snapshot()
        try WireCodec.encoder().encode(snapshot).write(to: f.workspace)
        await old.shutdown()
        let engine = try WorkspaceEngine(file: f.workspace)
        #expect(await engine.snapshot().changeHistory?.isEmpty == true)
        let id = try #require(await engine.send(.create(parentID: nil, title: "New", content: .note(body: "contents"))))
        try await engine.send(.undo)
        await engine.shutdown()
        let next = try WorkspaceEngine(file: f.workspace)
        try await next.send(.redo)
        #expect(await next.snapshot().node(id)?.content.text == "contents")
        await next.shutdown()
    }

    @Test func ambiguousInterruptedMoveLeavesBothPathsUntouched() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let engine = try WorkspaceEngine(file: f.workspace)
        let (id, target) = try await f.setup(engine)
        let history = await engine.snapshot().changeHistory
        await engine.shutdown()
        let change = LocalFileChange(id: id, originalParent: nil, folderID: target,
            source: f.source, destination: f.destination, copy: false, sourceStamp: FileStamp.read(f.source.path))
        try f.interrupt(.transfer([change], undo: false))
        try Data("external".utf8).write(to: f.destination)
        let next = try WorkspaceEngine(file: f.workspace)
        #expect(await next.snapshot().recoveryNotice?.contains(f.destination.path) == true)
        #expect(await next.snapshot().changeHistory == history)
        #expect(try String(contentsOf: f.destination, encoding: .utf8) == "external")
        #expect(try String(contentsOf: f.source, encoding: .utf8) == "original")
        await next.shutdown()
    }

    @Test func cannotMoveWhenTheIntentCannotBeSaved() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let engine = try WorkspaceEngine(file: f.workspace)
        let (id, target) = try await f.setup(engine)
        let before = await engine.snapshot().changeHistory
        let manager = FileManager.default
        let backup = f.root.appendingPathComponent("before.json")
        try manager.moveItem(at: f.workspace, to: backup)
        try manager.createDirectory(at: f.workspace, withIntermediateDirectories: false)
        let drop = LocalFileDrop(source: .resources([id]), folderID: target, copy: false)
        await #expect(throws: WorkspaceError.self) { _ = try await engine.send(.transferFiles(drop)) }
        #expect(await engine.snapshot().recoveryNotice != nil)
        #expect(await engine.snapshot().changeHistory == before)
        #expect(try String(contentsOf: f.source, encoding: .utf8) == "original")
        #expect(!manager.fileExists(atPath: f.destination.path))
        try manager.removeItem(at: f.workspace)
        try manager.moveItem(at: backup, to: f.workspace)
        try await engine.send(.transferFiles(drop))
        #expect(await engine.snapshot().recoveryNotice == nil)
        #expect(try String(contentsOf: f.destination, encoding: .utf8) == "original")
        await engine.shutdown()
    }

    @Test func historyBoundProtectsTheMostRecentTransition() throws {
        var journal = WorkspaceJournal()
        let state = WorkspaceSnapshot()
        for i in 0...100 { journal.record(.created(String(i)), in: state) }
        #expect(journal.summaries.count == 100)
        let id = try #require(journal.undo.last?.info.id)
        let large = String(repeating: "a", count: 1024 * 1024)
        let nodes = (0..<33).map { ResourceNode(title: String($0), content: .note(body: large)) }
        journal.complete(.restoreCreation("100", nodes, [:]), direction: .undo(id), state: state)
        #expect(journal.undo.isEmpty)
        #expect(journal.redo.count == 1)
        #expect(journal.summaries.first?.canRedo == true)
    }
}
