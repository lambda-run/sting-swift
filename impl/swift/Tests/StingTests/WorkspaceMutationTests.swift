import Foundation
import Testing
import StingProtocol
import StingProviders
@testable import StingRuntime

private actor MutationLatch {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        guard !released else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        released = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

private actor CollectorCalls {
    private(set) var count = 0
    func record() { count += 1 }
}

private struct ObservedCollector: CommandProvider {
    let calls: CollectorCalls
    func execute(command: String, directory: String) -> AsyncThrowingStream<ProcessEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                await calls.record()
                continuation.yield(.output(Data("42".utf8)))
                continuation.yield(.exited(0))
                continuation.finish()
            }
        }
    }
}

private struct ControlledActionModel: ModelProvider {
    let events: AsyncThrowingStream<ModelEvent, Error>
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> { events }
}

struct WorkspaceMutationTests {
    private static let schedulingWindow: Duration = .milliseconds(40)

    // A failed assertion must not strand another test task holding the gate.
    private func fallback(_ latches: MutationLatch...) -> Task<Void, Never> {
        Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            for latch in latches { await latch.release() }
        }
    }

    @Test func collectorWaitsForMutationAndCannotReviveRemovedResource() async throws {
        let calls = CollectorCalls(),
            engine = try WorkspaceEngine(provider: ObservedCollector(calls: calls))
        let target = try #require(
            await engine.send(
                .create(parentID: nil, title: "Collector target", content: .note(body: ""))))
        let machine = try #require(await engine.snapshot().localMachine?.id)
        let entered = MutationLatch(), remove = MutationLatch(), unlock = MutationLatch(),
            removed = MutationLatch()
        let release = fallback(remove, unlock)
        defer { release.cancel() }
        let mutation = Task {
            try await engine.mutate {
                await entered.release()
                await remove.wait()
                _ = try await engine.apply(.removeMany(ids: [target]))
                await removed.release()
                await unlock.wait()
            }
        }
        await entered.wait()
        let column = ComputedColumn(
            id: "load", title: "Load", unit: "",
            source: .collector(machineID: machine, script: "printf 42", intervalSeconds: 1))
        let configuration = Task { try await engine.configureColumn(column, resourceID: target) }
        try await Task.sleep(for: Self.schedulingWindow)
        #expect(await engine.snapshot().node(target)?.computedColumns?.isEmpty != false)
        #expect(await calls.count == 0)
        await remove.release()
        await removed.wait()
        await unlock.release()
        try await mutation.value
        if case .success = await configuration.result {
            Issue.record("A collector was installed on a removed resource")
        }
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(target) == nil)
        #expect(await calls.count == 0)
        try snapshot.validate()
        await engine.shutdown()
    }

    @Test func streamedToolChildWaitsForMutationAndCannotBecomeOrphaned() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let events = AsyncThrowingStream<ModelEvent, Error>.makeStream()
        await engine.configureModel(
            id: "controlled", provider: ControlledActionModel(events: events.stream))
        let reply = try #require(
            await engine.send(
                .send(parentID: workspace, text: "Read this workspace", providerID: "controlled")))
        let entered = MutationLatch(), remove = MutationLatch(), unlock = MutationLatch(),
            removed = MutationLatch()
        let release = fallback(remove, unlock)
        defer { release.cancel() }
        let mutation = Task {
            try await engine.mutate {
                await entered.release()
                await remove.wait()
                _ = try await engine.apply(.removeMany(ids: [reply]))
                await removed.release()
                await unlock.wait()
            }
        }
        await entered.wait()
        events.continuation.yield(
            .toolCall(
                ActionCall(
                    id: "read", name: BuiltinAction.resourceRead.rawValue,
                    arguments: [ActionField.resourceID.rawValue: .string(workspace)])))
        events.continuation.finish()
        // Receiving the model turn proves the stream reached the engine while
        // structural mutation ownership remains with the removal transaction.
        for _ in 0..<100 {
            if await engine.snapshot().node(reply)?.modelTurns?.isEmpty == false { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await engine.snapshot().node(reply)?.modelTurns?.isEmpty == false)
        try await Task.sleep(for: Self.schedulingWindow)
        #expect(await engine.snapshot().children(of: reply).isEmpty)
        await remove.release()
        await removed.wait()
        await unlock.release()
        try await mutation.value
        try await Task.sleep(for: Self.schedulingWindow)
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(reply) == nil)
        #expect(snapshot.children(of: reply).isEmpty)
        try snapshot.validate()
        await engine.shutdown()
    }

    @Test func removalRevalidatesProtectedDescendantsAfterWaitingForMutation() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let target = try #require(
            await engine.send(
                .create(parentID: workspace, title: "Saved chat", content: .note(body: ""))))
        let authorized = MutationLatch()
        let registry = try await engine.actionRegistry { _, _, _ in
            await authorized.release()
            return true
        }
        let entered = MutationLatch(), addFile = MutationLatch(), unlock = MutationLatch(),
            added = MutationLatch()
        let release = fallback(addFile, unlock)
        defer { release.cancel() }
        // No disk operation is expected: the action must reject this file node.
        let protectedPath = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString
        ).path
        let mutation = Task {
            try await engine.mutate {
                await entered.release()
                await addFile.wait()
                _ = try await engine.apply(
                    .create(
                        parentID: target, title: "Protected file",
                        content: .artifact(path: protectedPath)))
                await added.release()
                await unlock.wait()
            }
        }
        await entered.wait()
        let removal = Task {
            await registry.invoke(
                ActionCall(
                    id: "remove", name: BuiltinAction.resourceRemove.rawValue,
                    arguments: [ActionField.resourceIDs.rawValue: .array([.string(target)])]),
                context: ActionContext(workspaceID: workspace, origin: .model))
        }
        await authorized.wait()
        try await Task.sleep(for: Self.schedulingWindow)
        await addFile.release()
        await added.wait()
        await unlock.release()
        try await mutation.value
        #expect(await removal.value.isError)
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(target) != nil)
        #expect(
            snapshot.children(of: target).contains { $0.content == .artifact(path: protectedPath) })
        try snapshot.validate()
        await engine.shutdown()
    }
}
