import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime

private actor QueueProbe {
    var started = 0
    var messages: [[ModelTurn]] = []
    var release: CheckedContinuation<Void, Never>?
    func enter(_ value: [ModelTurn]) async {
        started += 1
        messages.append(value)
        if started == 1 { await withCheckedContinuation { release = $0 } }
    }
    func finishFirst() {
        release?.resume()
        release = nil
    }
}
private struct QueuedModel: ModelProvider {
    let probe: QueueProbe
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await probe.enter(messages)
                continuation.yield(.text("Completed"))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
struct ConversationQueueTests {
    @Test func followUpWaitsForThePreviousReplyBeforeBuildingHistory() async throws {
        let engine = try WorkspaceEngine()
        let probe = QueueProbe()
        await engine.configureModel(id: "fixture", provider: QueuedModel(probe: probe))
        let chat = try #require(
            try await engine.send(.create(parentID: nil, title: "Chat", content: .conversation)))
        let first = try #require(try await engine.send(.send(parentID: chat, text: "First", providerID: "fixture")))
        for _ in 0..<100 {
            if await probe.started == 1 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let followUp = Task {
            try await engine.send(.send(parentID: first, text: "Second", providerID: "fixture"))
        }
        try await Task.sleep(for: .milliseconds(40))
        #expect(await probe.started == 1)
        let third = Task {
            try await engine.send(.send(parentID: first, text: "Third", providerID: "fixture"))
        }
        try await Task.sleep(for: .milliseconds(40))
        #expect(await probe.started == 1)
        await probe.finishFirst()
        _ = try await followUp.value
        let id = try #require(try await third.value)
        for _ in 0..<100 {
            if await engine.snapshot().node(id)?.status == .complete { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await probe.started == 3)
        let history = try #require(await probe.messages.last)
        #expect(history.contains { $0.role == .assistant && $0.content == "Completed" })
        #expect(history.filter { $0.role == .assistant && $0.content == "Completed" }.count == 2)
        #expect(history.contains { $0.role == .user && $0.content == "Second" })
        #expect(history.last?.content == "Third")
        await engine.shutdown()
    }

    @Test func interruptedCallsGetResultsBeforeTheNextUserTurn() throws {
        let a = ActionCall(id: "a", name: "command_run", arguments: [:])
        let b = ActionCall(id: "b", name: "resource_read", arguments: [:])
        let output = ActionResult(callID: "a", content: .string("done"))
        let repaired = ModelTurn.completingToolResults([
            .init(role: .assistant, toolCalls: [a, b]),
            .init(role: .tool, toolResults: [output]),
            .init(role: .user, content: "Continue"),
        ])
        #expect(repaired.count == 4)
        #expect(repaired[1].toolResults == [output])
        #expect(repaired[2].toolResults.first?.callID == "b")
        #expect(repaired[2].toolResults.first?.isError == true)
        #expect(repaired[3].role == .user)
        #expect(ModelTurn.completingToolResults(repaired) == repaired)
        let json =
            try JSONSerialization.jsonObject(
                with: ModelRequestBody.encode(
                    repaired,
                    model: "fixture", style: .responses)) as! [String: Any]
        let input = json["input"] as! [[String: Any]]
        #expect(input.filter { $0["type"] as? String == "function_call_output" }.count == 2)
    }
}
