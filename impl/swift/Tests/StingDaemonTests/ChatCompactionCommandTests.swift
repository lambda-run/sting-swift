import Foundation
import StingProtocol
import StingProviders
import StingRuntime
import Testing

private actor CompactionProbe {
    var messages: [[ModelTurn]] = []
    func record(_ turns: [ModelTurn]) { messages.append(turns) }
}

private struct CompactionModel: ModelProvider {
    let probe: CompactionProbe
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                await probe.record(messages)
                continuation.yield(.text("Done"))
                continuation.finish()
            }
        }
    }
}

struct ChatCompactionCommandTests {
    @Test func checkpointSurvivesReloadAndOnlyChangesTheSelectedBranch() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        let chat = try #require(try await engine.send(.create(parentID: nil, title: "Chat", content: .conversation)))
        let original = "Keep the original goal. " + String(repeating: "old material ", count: 400)
        let first = try #require(try await engine.send(.create(parentID: chat, title: "Goal",
            content: .message(role: .user, body: original))))
        let branch = try #require(try await engine.send(.create(parentID: first, title: "Answer",
            content: .message(role: .assistant, body: "Keep this decision."))))
        let sibling = try #require(try await engine.send(.create(parentID: first, title: "Other answer",
            content: .message(role: .assistant, body: "Other decision."))))
        let command = QueuedMessage(parentID: branch, text: "/compact", providerID: nil)
        let receipt = try #require(try await engine.send(.queueMessage(command)))
        #expect(try await engine.send(.queueMessage(command)) == receipt)
        let secondReceipt = try #require(try await engine.send(.send(parentID: receipt, text: "/compaction", providerID: nil)))
        #expect(await engine.snapshot().node(secondReceipt)?.content.text.contains("already compact") == true)
        await engine.shutdown()

        let restored = try WorkspaceEngine(file: file)
        let probe = CompactionProbe()
        await restored.configureModel(id: "fixture", provider: CompactionModel(probe: probe))
        for parent in [secondReceipt, sibling] {
            let reply = try #require(try await restored.send(.send(parentID: parent, text: "Continue", providerID: "fixture")))
            for _ in 0..<200 {
                if await restored.snapshot().node(reply)?.status == .complete { break }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        let messages = await probe.messages
        #expect(messages.count == 2)
        let compacted = try #require(messages.first).filter { !$0.role.isInstruction }
        #expect(compacted.count == 2)
        #expect(compacted.first?.content.contains("original goal") == true)
        #expect(compacted.first?.content.contains("Keep this decision.") == true)
        #expect(compacted.first?.content.contains("/compact") == false)
        let summary = try #require(compacted.first)
        #expect(summary.content.utf8.count < original.utf8.count)
        #expect(compacted.last?.content == "Continue")
        #expect(messages.last?.contains { $0.content == original } == true)
        #expect(await restored.snapshot().node(first)?.content.text == original)
        await restored.shutdown()
    }
}
