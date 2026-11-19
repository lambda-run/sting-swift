import Foundation
import Testing
import StingProtocol
import StingProviders
@testable import StingRuntime

private final class LifecycleModel: ModelProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var streams: [AsyncThrowingStream<ModelEvent, Error>.Continuation] = []
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<ModelEvent, Error>.makeStream()
        lock.lock()
        streams.append(continuation)
        lock.unlock()
        continuation.yield(.usage(input: 7, output: 3))
        continuation.yield(.text("Working"))
        return stream
    }
    func finish(_ index: Int, error: Error? = nil) {
        lock.lock()
        let continuation = streams[index]
        lock.unlock()
        continuation.finish(throwing: error)
    }
}

private final class OverflowLifecycleModel: ModelProvider, @unchecked Sendable {
    private let lock = NSLock()
    private let resourceID: String
    private var requests = 0
    private var cancelled = false
    init(resourceID: String) { self.resourceID = resourceID }
    var supportsTools: Bool { true }
    var overflowStreamCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        lock.lock()
        requests += 1
        let round = requests
        lock.unlock()
        return AsyncThrowingStream { continuation in
            if round == 1 {
                continuation.yield(.usage(input: 7, output: 3))
                continuation.yield(.text(String(repeating: "A", count: 200_000)))
                continuation.yield(
                    .toolCall(
                        ActionCall(
                            id: "read", name: "resource_read",
                            arguments: ["resourceID": .string(resourceID)])))
                continuation.finish()
            } else {
                continuation.onTermination = { [self] reason in
                    if case .cancelled = reason {
                        lock.lock()
                        cancelled = true
                        lock.unlock()
                    }
                }
                continuation.yield(.usage(input: 11, output: 5))
                // Each round fits the model limit; their accumulated display does not.
                continuation.yield(.text(String(repeating: "B", count: 100_000)))
            }
        }
    }
}

struct OperationLifecycleTests {
    @Test func cumulativeOutputLimitUsesTerminalCleanup() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let model = OverflowLifecycleModel(resourceID: workspace)
        await engine.configureModel(id: "lifecycle", provider: model)
        let id = try await start(engine, parent: workspace)
        let reply = try await terminalReply(engine, id)
        #expect(reply.status == .failed)
        #expect(reply.output.contains("Response exceeded the 256 KiB display limit."))
        #expect(reply.content.text == String(repeating: "A", count: 200_000))
        #expect(reply.metrics.tokens == 26 && reply.metrics.tokensPerSecond == nil)
        #expect(reply.modelTurns?.last?.toolResults.first?.callID == "read")
        #expect(!(await engine.hasRetainedOperationState(id)))
        for _ in 0..<200 where !model.overflowStreamCancelled {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(model.overflowStreamCancelled)
        await engine.shutdown()
    }
    private func liveReply(_ engine: WorkspaceEngine, _ id: String) async throws -> ResourceNode {
        for _ in 0..<200 {
            if let node = await engine.snapshot().node(id), node.metrics.tokensPerSecond != nil {
                return node
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw WorkspaceError.invalid("Reply did not report live usage")
    }
    private func terminalReply(_ engine: WorkspaceEngine, _ id: String) async throws -> ResourceNode
    {
        for _ in 0..<200 {
            if let node = await engine.snapshot().node(id), node.status != .running { return node }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw WorkspaceError.invalid("Reply did not reach a terminal state")
    }
    private func start(_ engine: WorkspaceEngine, parent: String) async throws -> String {
        try #require(
            await engine.send(.send(parentID: parent, text: "Run", providerID: "lifecycle")))
    }
    @Test func failedModelClearsLiveRateAndRetainsUsage() async throws {
        let engine = try WorkspaceEngine(), model = LifecycleModel()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.configureModel(id: "lifecycle", provider: model)
        let id = try await start(engine, parent: workspace)
        #expect(try await liveReply(engine, id).metrics.tokens == 10)
        model.finish(0, error: WorkspaceError.invalid("Test failure"))
        let reply = try await terminalReply(engine, id)
        #expect(reply.status == .failed && reply.metrics.tokensPerSecond == nil)
        #expect(reply.metrics.tokens == 10)
        await engine.shutdown()
    }
    @Test func cancellingOldReplyCannotClearNewReplyRate() async throws {
        let engine = try WorkspaceEngine(), model = LifecycleModel()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.configureModel(id: "lifecycle", provider: model)
        let first = try await start(engine, parent: workspace)
        _ = try await liveReply(engine, first)
        _ = try await engine.send(.cancel(id: first))
        let cancelled = try #require(await engine.snapshot().node(first))
        #expect(cancelled.status == .cancelled && cancelled.metrics.tokensPerSecond == nil)
        #expect(cancelled.metrics.tokens == 10)
        let second = try await start(engine, parent: workspace)
        _ = try await liveReply(engine, second)
        model.finish(0, error: WorkspaceError.invalid("Late failure from cancelled request"))
        let running = try #require(await engine.snapshot().node(second))
        #expect(running.status == .running && running.metrics.tokensPerSecond != nil)
        model.finish(1)
        let complete = try await terminalReply(engine, second)
        #expect(complete.status == .complete && complete.metrics.tokensPerSecond == nil)
        #expect(complete.metrics.tokens == 10)
        await engine.shutdown()
    }
    @Test func taskCancellationClearsDescendantLiveRates() async throws {
        let engine = try WorkspaceEngine(), model = LifecycleModel()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.configureModel(id: "lifecycle", provider: model)
        let task = try #require(
            await engine.send(
                .startTask(
                    parentID: workspace, objective: "Run a task", providerID: "lifecycle",
                    contextIDs: [], approvalMode: .automatic)))
        let run = try #require(await engine.snapshot().node(task)?.task?.activeOperationID)
        _ = try await liveReply(engine, run)
        _ = try await engine.send(.cancel(id: task))
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(task)?.status == .cancelled)
        #expect(snapshot.node(run)?.metrics.tokensPerSecond == nil)
        #expect(snapshot.node(run)?.metrics.tokens == 10)
        await engine.shutdown()
    }
    @Test func shutdownClearsLiveModelRates() async throws {
        let engine = try WorkspaceEngine(), model = LifecycleModel()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.configureModel(id: "lifecycle", provider: model)
        let id = try await start(engine, parent: workspace)
        _ = try await liveReply(engine, id)
        await engine.shutdown()
        let reply = try #require(await engine.snapshot().node(id))
        #expect(reply.status == .cancelled && reply.metrics.tokensPerSecond == nil)
        #expect(reply.metrics.tokens == 10)
    }
}
