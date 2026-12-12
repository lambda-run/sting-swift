import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingProviders

private actor ProcessFailureBarrier {
    let started: AsyncStream<Void>.Continuation
    private var pending: CheckedContinuation<Void, Never>?
    init(started: AsyncStream<Void>.Continuation) { self.started = started }
    func wait() async {
        await withCheckedContinuation {
            pending = $0
            started.yield(())
        }
    }
    func release() {
        pending?.resume()
        pending = nil
    }
}
private struct DelayedProcessFailure: CommandProvider {
    let barrier: ProcessFailureBarrier
    func execute(command: String, directory: String) -> AsyncThrowingStream<ProcessEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: WorkspaceError.invalid("Late process failure")) }
    }
    func waitForCancellation() async { await barrier.wait() }
}

struct WorkspaceTests {
    @Test func rejectsCyclesWithoutMutatingTree() async throws {
        let engine = try WorkspaceEngine()
        let a = try #require(
            await engine.send(.create(parentID: nil, title: "A", content: .folder)))
        let b = try #require(await engine.send(.create(parentID: a, title: "B", content: .folder)))
        await #expect(throws: WorkspaceError.self) {
            try await engine.send(.move(id: a, parentID: b))
        }
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(a)?.parentID == nil)
        try snapshot.validate()
    }

    @Test func persistsBranchAndRejectsCorruptStore() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        let id = try #require(
            await engine.send(.create(parentID: nil, title: "Test", content: .conversation)))
        try await engine.send(.send(parentID: id, text: "Remember this"))
        let restored = try WorkspaceEngine(file: file)
        let snapshot = await restored.snapshot()
        #expect(snapshot.node(id)?.title == "Test")
        #expect(snapshot.children(of: id).first?.content.text == "Remember this")
        #expect(snapshot.descendants(of: id).count == 1)
        try Data("not json".utf8).write(to: file)
        #expect(throws: (any Error).self) { try WorkspaceEngine(file: file) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "not json")
    }

    @Test func metricsRollUpWithoutDoubleCountingMachineMemory() throws {
        let root = ResourceNode(
            id: "r", title: "Root", content: .machine(host: "local"),
            metrics: Metrics(memoryBytes: 100))
        let a = ResourceNode(
            id: "a", parentID: "r", title: "Process", content: .process(command: "echo"),
            metrics: Metrics(tokens: 30, bytes: 16, memoryBytes: 20))
        let b = ResourceNode(
            id: "b", parentID: "a", title: "Reply", content: .message(role: .assistant, body: "hi"),
            metrics: Metrics(tokens: 12))
        let snapshot = WorkspaceSnapshot(nodes: [root, a, b])
        try snapshot.validate()
        #expect(snapshot.aggregate("r").tokens == 42)
        #expect(snapshot.aggregate("r").memoryBytes == 100)
        #expect(snapshot.aggregate("r").bytes == 16)
    }

    @Test func removesWholeSubtree() async throws {
        let engine = try WorkspaceEngine()
        let root = try #require(
            await engine.send(.create(parentID: nil, title: "Parent", content: .folder)))
        let child = try #require(
            await engine.send(
                .create(parentID: root, title: "Child", content: .note(body: "hello"))))
        try await engine.send(.remove(id: root))
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(root) == nil)
        #expect(snapshot.node(child) == nil)
        #expect(snapshot.localMachine != nil)
        try snapshot.validate()
    }

    @Test func localCommandStreamsAndRecordsExit() async throws {
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .run(
                    parentID: nil, command: "printf 'hello ✓'; printf ' error' >&2",
                    directory: "/tmp")))
        let result = try await waitForExit(engine, id)
        #expect(result.status == .complete)
        #expect(result.execution?.exitCode == 0)
        #expect(result.output.contains("hello ✓"))
        #expect(result.output.contains("error"))
        #expect((result.metrics.bytes ?? 0) > 0)
        let bad = try #require(
            await engine.send(.run(parentID: nil, command: "exit 7", directory: "/tmp")))
        let failed = try await waitForExit(engine, bad)
        #expect(failed.status == .failed)
        #expect(failed.execution?.exitCode == 7)
    }

    @Test(.timeLimit(.minutes(1))) func cancellationCannotBeOverwrittenByLateFailure() async throws
    {
        let started = AsyncStream<Void>.makeStream()
        let barrier = ProcessFailureBarrier(started: started.continuation)
        let engine = try WorkspaceEngine(provider: DelayedProcessFailure(barrier: barrier))
        let id = try #require(
            await engine.send(.run(parentID: nil, command: "fixture", directory: "/tmp")))
        var iterator = started.stream.makeAsyncIterator()
        // The provider already failed; hold cleanup before the engine applies that failure.
        await iterator.next()
        try await engine.send(.cancel(id: id))
        await barrier.release()
        // Shutdown joins retained cancellation cleanup, including the late finish callback.
        await engine.shutdown()
        let node = try #require(await engine.snapshot().node(id))
        #expect(node.status == .cancelled)
        #expect(!node.output.contains("Late process failure"))
    }

    @Test func boundedOutputKeepsTailAndTotalByteCount() async throws {
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .run(
                    parentID: nil, command: "head -c 350000 /dev/zero | tr '\\0' x; printf END",
                    directory: "/tmp")))
        let node = try await waitForExit(engine, id)
        #expect(node.status == .complete)
        #expect(node.output.utf8.count < 263000)
        #expect(node.output.contains("END"))
        #expect(node.metrics.bytes == 350003)
    }

    @Test func wireRoundTripAndUnknownCommandRejection() throws {
        let command = WorkspaceCommand.create(parentID: nil, title: "Test", content: .conversation)
        let data = try WireCodec.encoder().encode(WireRequest(id: "abc", command: command))
        let decoded = try WireCodec.decoder().decode(WireRequest.self, from: data)
        #expect(decoded.id == "abc")
        if case .create(let parent, let title, _) = decoded.command {
            #expect(parent == nil)
            #expect(title == "Test")
        } else {
            Issue.record("Wrong command")
        }
        let unknown = Data(#"{"version":1,"id":"x","command":{"explode":{}}}"#.utf8)
        #expect(throws: (any Error).self) {
            try WireCodec.decoder().decode(WireRequest.self, from: unknown)
        }
    }

    private func waitForExit(_ engine: WorkspaceEngine, _ id: String) async throws -> ResourceNode {
        for _ in 0..<200 {
            if let node = await engine.snapshot().node(id), node.status != .running { return node }
            try await Task.sleep(for: .milliseconds(25))
        }
        await engine.shutdown()
        throw WorkspaceError.invalid("Process timed out in test")
    }
}
