import Foundation
import Testing
import StingProtocol
import StingRuntime

private actor ActionGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var executions = 0
    func wait() async {
        executions += 1
        guard !opened else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

private actor ActionResults {
    private var values: [String: ActionResult] = [:]
    func put(_ key: String, _ value: ActionResult) { values[key] = value }
    func get(_ key: String) -> ActionResult? { values[key] }
}

private actor ActionPhases {
    private(set) var validations = 0
    private(set) var authorizations = 0
    private(set) var handlers = 0
    func validate() -> Int {
        validations += 1
        return validations
    }
    func authorize() -> Bool {
        authorizations += 1
        return true
    }
    func handle() -> ActionValue {
        handlers += 1
        return .string("finished")
    }
}

struct ActionCancellationTests {
    private let call = ActionCall(id: "shared", name: "wait", arguments: [:])
    private let context = ActionContext(workspaceID: "workspace", origin: .model)

    private func eventually(_ condition: @escaping @Sendable () async -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while clock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return false
    }

    private func registry(gate: ActionGate, checkCancellation: Bool = true) async throws
        -> ActionRegistry
    {
        let registry = ActionRegistry()
        try await registry.register(
            ActionSpec(name: "wait", description: "Controlled fixture", effect: .read, fields: [:])
        ) { _, _ in
            await gate.wait()
            if checkCancellation { try Task.checkCancellation() }
            return .string("finished")
        }
        return registry
    }

    @Test(arguments: [true, false]) func cancellingOneCallerDoesNotCancelTheOther(cancelFirst: Bool)
        async throws
    {
        let gate = ActionGate(), results = ActionResults()
        let registry = try await registry(gate: gate)
        let first = Task { await results.put("first", registry.invoke(call, context: context)) }
        let joined = await eventually { await registry.activeCallerCount(for: call.id) == 1 }
        #expect(joined)
        let second = Task { await results.put("second", registry.invoke(call, context: context)) }
        let bothJoined = await eventually { await registry.activeCallerCount(for: call.id) == 2 }
        #expect(bothJoined)
        if cancelFirst { first.cancel() } else { second.cancel() }
        let cancelledKey = cancelFirst ? "first" : "second"
        let survivorKey = cancelFirst ? "second" : "first"
        let cancelledPromptly = await eventually {
            await results.get(cancelledKey)?.failure == .cancelled
        }
        #expect(cancelledPromptly)
        #expect(await results.get(survivorKey) == nil)
        await gate.open()
        await first.value
        await second.value
        #expect(await results.get(survivorKey)?.isError == false)
        #expect(await gate.executions == 1)
        #expect(await registry.invoke(call, context: context).content == .string("finished"))
    }

    @Test func explicitCancellationReleasesAllCallersBeforeHandlerStops() async throws {
        let gate = ActionGate(), results = ActionResults()
        let registry = try await registry(gate: gate)
        let first = Task { await results.put("first", registry.invoke(call, context: context)) }
        let second = Task { await results.put("second", registry.invoke(call, context: context)) }
        let bothJoined = await eventually { await registry.activeCallerCount(for: call.id) == 2 }
        #expect(bothJoined)
        await registry.cancel(call.id)
        let firstReturned = await eventually { await results.get("first")?.failure == .cancelled }
        let secondReturned = await eventually { await results.get("second")?.failure == .cancelled }
        #expect(firstReturned && secondReturned)
        await gate.open()
        await first.value
        await second.value
        #expect(await gate.executions == 1)
    }

    @Test func alreadyCancelledCallerDoesNotExecute() async throws {
        let gate = ActionGate()
        let registry = try await registry(gate: gate, checkCancellation: false)
        await gate.open()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await registry.invoke(call, context: context)
        }
        #expect(await task.value.failure == .cancelled)
        #expect(await gate.executions == 0)
    }

    @Test(arguments: [1, 2]) func cancellationAfterPreflightDoesNotStartTheNextPhase(phase: Int)
        async throws
    {
        let gate = ActionGate(), phases = ActionPhases()
        let registry = ActionRegistry(authorize: { _, _, _ in await phases.authorize() })
        try await registry.register(
            ActionSpec(
                name: "wait", description: "Preflight fixture", effect: .workspaceWrite, fields: [:]
            ),
            validate: { _, _ in
                if await phases.validate() == phase { await gate.wait() }
            }
        ) { _, _ in await phases.handle() }
        let task = Task { await registry.invoke(call, context: context) }
        let started = await eventually { await gate.executions == 1 }
        #expect(started)
        task.cancel()
        let detached = await eventually { await registry.activeCallerCount(for: call.id) == 0 }
        #expect(detached)
        await gate.open()
        await registry.shutdown()
        #expect(await task.value.failure == .cancelled)
        #expect(await phases.handlers == 0)
        #expect(await phases.authorizations == (phase == 1 ? 0 : 1))
    }

    @Test func finalCallerCancellationIsCachedWithoutStartingAnotherHandler() async throws {
        let gate = ActionGate(), results = ActionResults()
        let registry = try await registry(gate: gate, checkCancellation: false)
        let task = Task { await results.put("caller", registry.invoke(call, context: context)) }
        let started = await eventually { await gate.executions == 1 }
        #expect(started)
        task.cancel()
        let returned = await eventually { await results.get("caller")?.failure == .cancelled }
        #expect(returned)
        #expect(await registry.isInFlight(call.id))
        #expect(await registry.invoke(call, context: context).failure == .cancelled)
        await gate.open()
        let drained = await eventually { await !registry.isInFlight(call.id) }
        #expect(drained)
        await task.value
        #expect(await registry.invoke(call, context: context).failure == .cancelled)
        #expect(await gate.executions == 1)
    }

    @Test func shutdownWaitsForCleanupAndRejectsNewActions() async throws {
        let gate = ActionGate(), results = ActionResults()
        let registry = try await registry(gate: gate)
        let task = Task { await results.put("caller", registry.invoke(call, context: context)) }
        let started = await eventually { await gate.executions == 1 }
        #expect(started)
        let shutdown = Task {
            await registry.shutdown()
            await results.put("shutdown", ActionResult(callID: "shutdown", content: .null))
        }
        let returned = await eventually { await results.get("caller")?.failure == .cancelled }
        #expect(returned)
        #expect(await results.get("shutdown") == nil)
        let rejected = await registry.invoke(
            ActionCall(id: "new", name: "wait", arguments: [:]), context: context)
        #expect(rejected.failure == .failed)
        await gate.open()
        await shutdown.value
        await task.value
        await registry.shutdown()  // Repeated shutdown is safe.
        #expect(await gate.executions == 1)
        #expect(await !registry.isInFlight(call.id))
    }

    @Test func cancelledCacheReaderDoesNotPoisonSuccessfulResult() async throws {
        let gate = ActionGate()
        await gate.open()
        let registry = try await registry(gate: gate)
        let original = await registry.invoke(call, context: context)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await registry.invoke(call, context: context)
        }
        #expect(await cancelled.value.failure == .cancelled)
        await registry.cancel(call.id)  // Completed actions stay completed.
        #expect(await registry.invoke(call, context: context) == original)
        #expect(await gate.executions == 1)
    }
}
