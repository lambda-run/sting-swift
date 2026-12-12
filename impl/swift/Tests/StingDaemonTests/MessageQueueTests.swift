import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime

private actor MessageQueueProbe {
    var requests: [[ModelTurn]] = []
    var first: AsyncThrowingStream<ModelEvent, Error>.Continuation?
    func begin(_ messages: [ModelTurn], _ output: AsyncThrowingStream<ModelEvent, Error>.Continuation) {
        requests.append(messages)
        if requests.count == 1 { first = output }
        else { output.yield(.text("Finished")); output.finish() }
    }
    func release() {
        first?.yield(.text("First result")); first?.finish(); first = nil
    }
}
private struct MessageQueueModel: ModelProvider {
    var probe: MessageQueueProbe
    func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { output in Task { await probe.begin(messages, output) } }
    }
}
private struct QueueDecisionModel: ModelProvider {
    var answer: String
    func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { $0.yield(.text(answer)); $0.finish() }
    }
}
private actor CountingQueueDecision: ModelProvider {
    private(set) var calls = 0
    private func record() { calls += 1 }
    nonisolated func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { output in
            Task {
                await self.record()
                output.yield(.text(#"{"action":"wait","confidence":1,"reason":"Keep order"}"#))
                output.finish()
            }
        }
    }
}
private struct DelayedQueueDecisionModel: ModelProvider {
    func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: .milliseconds(2100))
                    continuation.yield(.text("{\"action\":\"interrupt\",\"reason\":\"User asks to stop current work\"}"))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

struct MessageQueueTests {
    @Test func blankComposerCreatesOneFreshChatAndContinuesIt() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let existing = try #require(await engine.send(.create(parentID: workspace, title: "Earlier chat", content: .conversation)))
        await engine.configureModel(id: "test", provider: QueueDecisionModel(answer: "Hello"))
        let first = QueuedMessage(parentID: workspace, text: "hi how are you", providerID: "test",
                                  action: nil, startsNewConversation: true)
        _ = try await engine.send(.queueMessage(first))
        _ = try await engine.send(.queueMessage(first))
        let delivered = try await waitFor(engine, id: first.id, status: .complete)
        let snapshot = await engine.snapshot()
        #expect(snapshot.children(of: workspace).filter { $0.content == .conversation }.count == 2)
        #expect(delivered.parentID != existing && delivered.decision == nil)
        #expect(ConversationDestination.presentation(for: delivered, snapshot: snapshot) == delivered.parentID)
        #expect(snapshot.children(of: delivered.parentID).filter { $0.content.text == "hi how are you" }.count == 1)
        #expect(snapshot.node(delivered.resultID)?.content.text == "Hello")
        let followUp = QueuedMessage(parentID: delivered.parentID, text: "Thanks", providerID: "test")
        _ = try await engine.send(.queueMessage(followUp))
        let done = try await waitFor(engine, id: followUp.id, status: .complete)
        let final = await engine.snapshot()
        #expect(final.node(done.resultID)?.parentID.flatMap { final.node($0)?.parentID } == delivered.resultID)
        await engine.shutdown()
    }

    @Test func simultaneousAutomaticSendsDispatchOneAndClassifyOnlyTheBusyFollowUp() async throws {
        let engine = try WorkspaceEngine(), probe = MessageQueueProbe(), decisions = CountingQueueDecision()
        await engine.configureModel(id: "test", provider: MessageQueueModel(probe: probe))
        await engine.configureModel(id: ConnectionRole.decision.routingID, provider: decisions)
        let chat = try #require(try await engine.send(.create(parentID: nil, title: "Chat", content: .conversation)))
        let a = QueuedMessage(parentID: chat, text: "A", providerID: "test", action: nil)
        let b = QueuedMessage(parentID: chat, text: "B", providerID: "test", action: nil)
        async let first = engine.send(.queueMessage(a))
        async let second = engine.send(.queueMessage(b))
        _ = try await (first, second)

        let accepted = try #require(await engine.snapshot().messageQueue)
        let running = try #require(accepted.first { $0.status == .running })
        #expect(running.resultID != nil && running.decision == nil)
        let pending = running.id == a.id ? b : a
        let waiting = try await waitFor(engine, id: pending.id, status: .waiting)
        #expect(waiting.decision?.source == .model)
        #expect(waiting.predecessorID == running.id)
        _ = try await engine.send(.queueMessage(running.id == a.id ? a : b))
        #expect(await decisions.calls == 1)
        for _ in 0..<200 {
            if await probe.requests.count == 1 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await probe.requests.count == 1)
        await probe.release()
        _ = try await waitFor(engine, id: pending.id, status: .complete)

        let idle = QueuedMessage(parentID: chat, text: "C", providerID: "test", action: nil)
        _ = try await engine.send(.queueMessage(idle))
        let done = try await waitFor(engine, id: idle.id, status: .complete)
        #expect(done.decision == nil && done.resultID != nil)
        #expect(await decisions.calls == 1)
        #expect(await probe.requests.count == 3)
        await engine.shutdown()
    }

    @Test func aStopMessageFollowsTheDecisionModelRatherThanAKeywordRule() async throws {
        for action in [MessageQueueAction.interrupt, .wait] {
            let (engine, probe, chat, first) = try await fixture()
            await engine.configureModel(id: ConnectionRole.decision.routingID,
                provider: QueueDecisionModel(answer: "{\"action\":\"\(action.rawValue)\",\"confidence\":0.4,\"reason\":\"Contextual decision\"}"))
            let request = QueuedMessage(parentID: chat, text: "STOP", providerID: "test", action: nil)
            _ = try await engine.send(.queueMessage(request))
            let result = try await waitFor(engine, id: request.id,
                status: action == .interrupt ? .complete : .waiting)
            #expect(result.action == action)
            #expect(result.decision?.source == .model)
            #expect(result.decision?.reason == "Contextual decision")
            #expect(await engine.snapshot().node(first)?.status == (action == .interrupt ? .cancelled : .running))
            await probe.release()
            await engine.shutdown()
        }
    }

    @Test func aMissingDecisionModelIsReportedAsAFallback() async throws {
        let (engine, probe, chat, _) = try await fixture()
        let request = QueuedMessage(parentID: chat, text: "STOP", providerID: "test", action: nil)
        _ = try await engine.send(.queueMessage(request))
        let waiting = try await waitFor(engine, id: request.id, status: .waiting)
        #expect(waiting.decision?.source == .unavailable)
        #expect(waiting.label == "Wait · fallback")
        await probe.release()
        await engine.shutdown()
    }

    @Test func decisionsAreNotSilentlyDiscardedAfterTwoSeconds() async {
        let decision = await MessageQueueClassifier.evaluate(context: "STOP", model: DelayedQueueDecisionModel())
        #expect(decision.source == .model && decision.action == .interrupt)
        #expect((decision.seconds ?? 0) >= 2)
    }

    @Test func timeoutAndMalformedRepliesAreDifferentFromAChosenWait() async {
        let timeout = await MessageQueueClassifier.evaluate(context: "STOP",
            model: DelayedQueueDecisionModel(), timeout: .milliseconds(10))
        #expect(timeout.source == .timeout && timeout.isFallback)
        let invalid = MessageQueueClassifier.parseDecision("not JSON")
        #expect(invalid.source == .invalid && invalid.isFallback)
        let selected = MessageQueueClassifier.parseDecision("```json\n{\"action\":\"wait\",\"reason\":\"This asks about the word STOP\"}\n```")
        #expect(selected.source == .model && !selected.isFallback)
        #expect(selected.action == .wait)
    }

    @Test func sendingToAFileCreatesOneChatAndQueuesRapidFollowUpsInOrder() async throws {
        let engine = try WorkspaceEngine()
        let probe = MessageQueueProbe()
        await engine.configureModel(id: "test", provider: MessageQueueModel(probe: probe))
        let file = try #require(try await engine.send(.create(parentID: nil,
            title: "Package.swift", content: .textFile(path: "/tmp/Package.swift", body: "let package = Package()"))))
        let first = QueuedMessage(parentID: file, text: "Clean this", providerID: "test")
        let second = QueuedMessage(parentID: file, text: "Review this", providerID: "test")
        _ = try await engine.send(.queueMessage(first))
        _ = try await engine.send(.queueMessage(second))
        var snapshot = await engine.snapshot()
        let chat = try #require(snapshot.messageQueue?.first { $0.id == first.id }?.parentID)
        #expect(chat != file)
        #expect(snapshot.node(chat)?.content == .conversation)
        #expect(snapshot.node(chat)?.parentID == file)
        #expect(snapshot.messageQueue?.first { $0.id == second.id }?.parentID == chat)
        #expect(snapshot.messageQueue?.first { $0.id == first.id }?.contextIDs.contains(file) == true)
        let third = QueuedMessage(parentID: chat, text: "Then explain it", providerID: "test")
        _ = try await engine.send(.queueMessage(third))
        _ = try await waitFor(engine, id: first.id, status: .running)
        for _ in 0..<200 {
            if await probe.requests.count == 1 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await probe.requests.count == 1)
        await probe.release()
        _ = try await waitFor(engine, id: third.id, status: .complete)
        let requests = await probe.requests
        #expect(requests.count == 3)
        #expect(requests[1].last?.content.contains("Review this") == true)
        #expect(requests[2].last?.content == "Then explain it")
        #expect(requests[2].contains { $0.content.contains("Clean this") })
        #expect(requests[2].contains { $0.content.contains("let package = Package()") })
        snapshot = await engine.snapshot()
        #expect(snapshot.children(of: file).filter { $0.content == .conversation }.count == 1)
        await engine.shutdown()
    }

    @Test func aLegacyFileDiscussionKeepsItsRunningThreadAndSourceContext() async throws {
        let engine = try WorkspaceEngine()
        let probe = MessageQueueProbe()
        await engine.configureModel(id: "test", provider: MessageQueueModel(probe: probe))
        let file = try #require(try await engine.send(.create(parentID: nil,
            title: "Old file", content: .note(body: "Original source"))))
        let legacy = try #require(try await engine.send(.create(parentID: file,
            title: "Earlier question", content: .message(role: .user, body: "Earlier question"))))
        let active = try #require(try await engine.send(.send(parentID: legacy, text: "First", providerID: "test")))
        let follow = QueuedMessage(parentID: file, text: "Follow up", providerID: "test")
        _ = try await engine.send(.queueMessage(follow))
        let queued = try #require(await engine.snapshot().messageQueue?.first { $0.id == follow.id })
        #expect(queued.parentID == legacy)
        #expect(queued.contextIDs.contains(file))
        #expect(queued.continuationID == active)
        for _ in 0..<200 {
            if await probe.requests.count == 1 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await probe.requests.count == 1)
        await probe.release()
        _ = try await waitFor(engine, id: follow.id, status: .complete)
        #expect(await probe.requests.last?.contains { $0.content == "Earlier question" } == true)
        #expect(await engine.snapshot().children(of: file).filter { $0.content == .conversation }.isEmpty == true)
        await engine.shutdown()
    }

    private func fixture() async throws -> (WorkspaceEngine, MessageQueueProbe, String, String) {
        let engine = try WorkspaceEngine()
        let probe = MessageQueueProbe()
        await engine.configureModel(id: "test", provider: MessageQueueModel(probe: probe))
        let chat = try #require(try await engine.send(.create(parentID: nil, title: "Chat", content: .conversation)))
        let first = try #require(try await engine.send(.send(parentID: chat, text: "First", providerID: "test")))
        for _ in 0..<200 {
            if await probe.requests.count == 1 { return (engine, probe, chat, first) }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw WorkspaceError.invalid("The model did not start")
    }
    private func waitFor(
        _ engine: WorkspaceEngine, id: String, status: QueuedMessage.Status
    ) async throws -> QueuedMessage {
        for _ in 0..<200 {
            if let entry = await engine.snapshot().messageQueue?.first(where: { $0.id == id }), entry.status == status {
                return entry
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        let snapshot = await engine.snapshot()
        let actual = snapshot.messageQueue?.first { $0.id == id }
        let trace = (snapshot.messageQueue ?? []).map {
            "\($0.text): \($0.status) parent=\($0.parentID) result=\($0.resultID ?? "nil") resultStatus=\(String(describing: snapshot.node($0.resultID)?.status))"
        }.joined(separator: "; ")
        throw WorkspaceError.invalid("Expected \(status), got \(String(describing: actual?.status)): \(trace)")
    }
    @Test func waitingMessagesPreserveOrderAndCompletedHistory() async throws {
        let (engine, probe, chat, _) = try await fixture()
        let second = QueuedMessage(parentID: chat, text: "Second", providerID: "test")
        let third = QueuedMessage(parentID: chat, text: "Third", providerID: "test")
        _ = try await engine.send(.queueMessage(second))
        _ = try await engine.send(.queueMessage(third))
        #expect(await probe.requests.count == 1)
        await probe.release()
        _ = try await waitFor(engine, id: third.id, status: .complete)
        let history = try #require(await probe.requests.last)
        #expect(history.contains { $0.content == "Second" && $0.role == .user })
        #expect(history.contains { $0.content == "First result" && $0.role == .assistant })
        #expect(history.last?.content == "Third")
        await engine.shutdown()
    }
    @Test func updateJoinsTheCurrentRunAtTheNextTurn() async throws {
        let (engine, probe, chat, first) = try await fixture()
        let update = QueuedMessage(parentID: chat, text: "Also cover tests", providerID: "test", action: .update)
        _ = try await engine.send(.queueMessage(update))
        _ = try await waitFor(engine, id: update.id, status: .updating)
        #expect(await probe.requests.count == 1)
        await probe.release()
        let applied = try await waitFor(engine, id: update.id, status: .applied)
        #expect(applied.resultID == first)
        for _ in 0..<200 {
            if await probe.requests.count == 2 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        for _ in 0..<200 {
            if await engine.snapshot().node(first)?.status == .complete { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await engine.snapshot().node(first)?.content.text == "First result\n\nFinished")
        #expect(await probe.requests.last?.last?.content == "Also cover tests")
        #expect(await engine.snapshot().node(first)?.modelTurns?.contains { $0.content == "Also cover tests" } == true)
        await engine.shutdown()
    }
    @Test func subtaskRunsIndependentlyAndKeepsItsOwnSession() async throws {
        let (engine, probe, chat, first) = try await fixture()
        let task = QueuedMessage(parentID: chat, text: "Check another thing", providerID: "test", action: .subtask)
        _ = try await engine.send(.queueMessage(task))
        let completed = try await waitFor(engine, id: task.id, status: .complete)
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(first)?.status == .running)
        let result = try #require(completed.resultID)
        #expect(SessionIdentity.root(for: result, snapshot: snapshot) != chat)
        #expect(snapshot.ancestors(of: result).contains { $0.id == first })
        await probe.release()
        await engine.shutdown()
    }
    @Test func interruptStopsCurrentRunAndOvertakesWaitingWork() async throws {
        let (engine, probe, chat, first) = try await fixture()
        let later = QueuedMessage(parentID: chat, text: "Later", providerID: "test")
        _ = try await engine.send(.queueMessage(later))
        let stop = QueuedMessage(parentID: chat, text: "Use the corrected folder", providerID: "test", action: .interrupt)
        _ = try await engine.send(.queueMessage(stop))
        _ = try await waitFor(engine, id: stop.id, status: .complete)
        _ = try await waitFor(engine, id: later.id, status: .complete)
        #expect(await engine.snapshot().node(first)?.status == .cancelled)
        let requests = await probe.requests
        #expect(requests[1].last?.content == "Use the corrected folder")
        #expect(requests[2].last?.content == "Later")
        #expect(requests[2].contains { $0.role == .user && $0.content == "Use the corrected folder" })
        await probe.release()
        await engine.shutdown()
    }
    @Test func manualOverrideAndCancellationDoNotSendTheOldQueuedRequest() async throws {
        let (engine, probe, chat, _) = try await fixture()
        let removed = QueuedMessage(parentID: chat, text: "Removed", providerID: "test")
        let changed = QueuedMessage(parentID: chat, text: "Changed", providerID: "test")
        _ = try await engine.send(.queueMessage(removed))
        _ = try await engine.send(.queueMessage(changed))
        try await engine.send(.cancelQueuedMessage(id: removed.id))
        try await engine.send(.routeQueuedMessage(id: changed.id, action: .subtask))
        _ = try await waitFor(engine, id: changed.id, status: .complete)
        #expect(await probe.requests.count == 2)
        #expect(await probe.requests.last?.last?.content == "Changed")
        #expect(await engine.snapshot().messageQueue?.first { $0.id == removed.id }?.status == .cancelled)
        await probe.release()
        await engine.shutdown()
    }
    @Test func autoUsesTheDecisionsRoleAndHonorsValidModelOutput() async throws {
        let (engine, probe, chat, _) = try await fixture()
        await engine.configureModel(id: ConnectionRole.decision.routingID,
            provider: QueueDecisionModel(answer: "{\"action\":\"update\",\"confidence\":0.99}"))
        let entry = QueuedMessage(parentID: chat, text: "Include tests", providerID: "test", action: nil)
        _ = try await engine.send(.queueMessage(entry))
        _ = try await waitFor(engine, id: entry.id, status: .updating)
        #expect(await probe.requests.count == 1)
        await probe.release()
        await engine.shutdown()
        #expect(MessageQueueClassifier.parse("{\"action\":\"interrupt\",\"confidence\":0.4}") == .interrupt)
        #expect(MessageQueueClassifier.parse("interrupt") == .wait)
        #expect(MessageQueueClassifier.parse("{\"action\":\"subtask\",\"confidence\":0.95}") == .subtask)
    }
    @Test func restartPreservesPendingTextWithoutReplayingCommands() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var snapshot = WorkspaceSnapshot(nodes: [root])
        snapshot.messageQueue = [QueuedMessage(parentID: "chat", text: "Keep me", providerID: "test")]
        try WireCodec.encoder().encode(snapshot).write(to: url)
        let engine = try WorkspaceEngine(file: url)
        let recovered = try #require(await engine.snapshot().messageQueue?.first)
        #expect(recovered.text == "Keep me")
        #expect(recovered.status == .cancelled)
        await engine.shutdown()
    }
}
