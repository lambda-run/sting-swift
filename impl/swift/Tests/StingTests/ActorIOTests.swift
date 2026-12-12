import Foundation
import Dispatch
import Testing
import StingProtocol
import StingProviders
import StingRender
@testable import StingRuntime

private actor PausedStorage: WorkspaceStorage {
    let began: AsyncStream<Void>.Continuation
    private var release: CheckedContinuation<Void, Never>?
    private(set) var revisions: [Int] = []
    init(began: AsyncStream<Void>.Continuation) { self.began = began }
    func write(_ snapshot: WorkspaceSnapshot, journal: WorkspaceJournal) async -> PersistenceReceipt {
        revisions.append(snapshot.revision)
        if revisions.count == 1 {
            await withCheckedContinuation {
                release = $0
                began.yield(())
            }
        }
        return PersistenceReceipt()
    }
    func resume() {
        release?.resume()
        release = nil
    }
}

struct ActorIOTests {
    @Test func persistenceNeverReplacesANewerCommitWithAnOlderSnapshot() async {
        let began = AsyncStream<Void>.makeStream()
        let storage = PausedStorage(began: began.continuation)
        let writer = WorkspacePersistence(storage: storage)
        var first = WorkspaceSnapshot()
        first.revision = 1
        let initial = Task { await writer.commit(first, barrier: true) }
        var iterator = began.stream.makeAsyncIterator()
        await iterator.next()
        // Snapshots can arrive out of order from suspended callers.
        let updates = [4, 2, 5, 3].map { revision in
            Task {
                var snapshot = WorkspaceSnapshot()
                snapshot.revision = revision
                return await writer.commit(snapshot, barrier: true)
            }
        }
        await storage.resume()
        _ = await initial.value
        for update in updates { #expect(await update.value.error == nil) }
        let revisions = await storage.revisions
        #expect(revisions == revisions.sorted())
        #expect(revisions.last == 5)
    }

    @Test func slowDiskCommitLeavesGraphReadableAndShutdownFlushes() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("workspace.json")
        let io = FileIO(label: "sting.test.paused-disk")
        let engine = try WorkspaceEngine(file: file, fileIO: io)
        let began = AsyncStream<Void>.makeStream(), release = DispatchSemaphore(value: 0)
        let blocked = Task {
            try await io.run {
                began.continuation.yield(())
                release.wait()
            }
        }
        var iterator = began.stream.makeAsyncIterator()
        await iterator.next()
        // Always release even on regression: a failed responsiveness check must
        // not leave the test process stuck in an uncancellable filesystem call.
        let fallback = Task {
            try await Task.sleep(for: .seconds(2))
            release.signal()
        }
        defer {
            release.signal()
            fallback.cancel()
        }
        let mutation = Task {
            try await engine.send(
                .create(
                    parentID: nil, title: "Saved after slow I/O", content: .note(body: "durable")))
        }
        let clock = ContinuousClock(), start = clock.now
        var visible = false
        for _ in 0..<100 {
            visible = await engine.snapshot().nodes.contains { $0.title == "Saved after slow I/O" }
            if visible { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(visible)
        #expect(start.duration(to: clock.now) < .seconds(1))
        release.signal()
        try await blocked.value
        let id = try #require(await mutation.value)
        await engine.shutdown()
        let restored = try WireCodec.decoder().decode(
            WorkspaceSnapshot.self, from: Data(contentsOf: file))
        #expect(restored.node(id)?.content == .note(body: "durable"))
    }

    @Test func simultaneousEditsKeepConflictAndUndoChecks() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("note.txt")
        try Data("original".utf8).write(to: path)
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "note", content: .artifact(path: path.path))))
        let document = try #require(await engine.openDocument(id))
        let first = Task { try await engine.saveDocument(document, text: "first") }
        let second = Task { try await engine.saveDocument(document, text: "second") }
        let results = await [first.result, second.result]
        #expect(results.filter { if case .success = $0 { true } else { false } }.count == 1)
        _ = try await engine.send(.undo)
        #expect(try String(contentsOf: path, encoding: .utf8) == "original")
        await engine.shutdown()
    }

    @Test func notebookPreparationIgnoresMetricsButTracksContentAndWidth() async {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let message = ResourceNode(
            id: "message", parentID: root.id, title: "Answer",
            content: .message(role: .assistant, body: "A paragraph that can wrap."))
        var snapshot = WorkspaceSnapshot(nodes: [root, message])
        let cache = NotebookPreparer()
        let initial = await cache.prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 300)
        snapshot.nodes[1].metrics.tokens = 200
        snapshot.nodes[1].updatedAt = Date()
        snapshot.revision += 1
        let reused = await cache.prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 300)
        #expect(await cache.preparationCount == 1)
        #expect(initial.height(width: 300) == reused.height(width: 300))
        snapshot.nodes[1].content = .message(role: .assistant, body: "Changed output")
        _ = await cache.prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 300)
        #expect(await cache.preparationCount == 2)
        _ = await cache.prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 600)
        #expect(await cache.preparationCount == 3)
    }
}
