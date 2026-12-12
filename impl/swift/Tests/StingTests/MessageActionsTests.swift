import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRender
import StingRuntime

private actor BranchHistory {
    var text: String?
    func set(_ turns: [ModelTurn]) { text = turns.map(\.content).joined(separator: "\n") }
}
private struct BranchModel: ModelProvider {
    let history: BranchHistory
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                await history.set(messages)
                continuation.yield(.text("Branch reply"))
                continuation.finish()
            }
        }
    }
}

struct MessageActionsTests {
    @Test func editingAReplyDropsStaleProviderItemsFromEveryTurn() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let chat = ResourceNode(title: "Chat", content: .conversation)
        var reply = ResourceNode(parentID: chat.id, title: "Reply", content: .message(role: .assistant, body: "Original"))
        let call = ActionCall(id: "lookup", name: "read", arguments: [:])
        let result = ActionResult(callID: call.id, content: .string("Evidence"))
        reply.modelTurns = [
            ModelTurn(role: .assistant, content: "Earlier", toolCalls: [call], providerFormat: .responses, providerItems: [.string("earlier")]),
            ModelTurn(role: .tool, content: "Evidence", toolResults: [result], providerFormat: .responses, providerItems: [.string("result")]),
            ModelTurn(role: .assistant, content: "Original", providerFormat: .responses, providerItems: [.string("original")]),
        ]
        try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: [chat, reply])).write(to: file)
        let engine = try WorkspaceEngine(file: file)
        let document = try #require(await engine.openDocument(reply.id))
        _ = try await engine.saveDocument(document, text: "Edited")
        #expect(await engine.snapshot().node(reply.id)?.modelTurns == [
            ModelTurn(role: .assistant, toolCalls: [call]),
            ModelTurn(role: .tool, content: "Evidence", toolResults: [result]),
            ModelTurn(role: .assistant, content: "Edited"),
        ])
        await engine.shutdown()
    }

    @Test func editingAndDeletingMessagesPreserveLaterMessagesAndSupportUndo() async throws {
        let engine = try WorkspaceEngine()
        let root = try #require(await engine.send(.create(parentID: nil, title: "Chat", content: .conversation)))
        let first = try #require(await engine.send(.create(parentID: root, title: "Question", content: .message(role: .user, body: "Question"))))
        let reply = try #require(await engine.send(.create(parentID: first, title: "Answer", content: .message(role: .assistant, body: "Original"))))
        let later = try #require(await engine.send(.create(parentID: reply, title: "Later", content: .message(role: .user, body: "Later"))))
        let document = try #require(await engine.openDocument(reply))
        _ = try await engine.saveDocument(document, text: "Edited")
        #expect(await engine.snapshot().node(reply)?.content == .message(role: .assistant, body: "Edited"))
        _ = try await engine.send(.undo)
        #expect(await engine.snapshot().node(reply)?.content == .message(role: .assistant, body: "Original"))
        _ = try await engine.send(.deleteMessage(id: reply))
        #expect(await engine.snapshot().node(reply) == nil)
        #expect(await engine.snapshot().node(later)?.parentID == first)
        _ = try await engine.send(.undo)
        #expect(await engine.snapshot().node(reply) != nil)
        #expect(await engine.snapshot().node(later)?.parentID == reply)
        try await engine.snapshot().validate()
        await engine.shutdown()
    }

    @Test func branchIncludesSelectedHistoryButNotLaterMessages() async throws {
        let engine = try WorkspaceEngine(), history = BranchHistory()
        await engine.configureModel(id: "test", provider: BranchModel(history: history))
        let outer = try #require(await engine.send(.create(parentID: nil, title: "Outer", content: .conversation)))
        _ = try await engine.send(.create(parentID: outer, title: "Other", content: .message(role: .user, body: "OTHER_THREAD")))
        let root = try #require(await engine.send(.create(parentID: outer, title: "Chat", content: .conversation)))
        let first = try #require(await engine.send(.create(parentID: root, title: "First", content: .message(role: .user, body: "EARLY_QUESTION"))))
        let reply = try #require(await engine.send(.create(parentID: first, title: "Answer", content: .message(role: .assistant, body: "EARLY_ANSWER"))))
        _ = try await engine.send(.create(parentID: reply, title: "Later", content: .message(role: .user, body: "LATER_QUESTION")))
        let branch = try #require(await engine.send(.create(parentID: reply, title: "Branch", content: .conversation)))
        _ = try await engine.send(.send(parentID: branch, text: "FOLLOW_UP", providerID: "test"))
        for _ in 0..<100 {
            if await history.text != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let text = try #require(await history.text)
        #expect(text.contains("EARLY_QUESTION") && text.contains("EARLY_ANSWER") && text.contains("FOLLOW_UP"))
        #expect(!text.contains("LATER_QUESTION"))
        #expect(!text.contains("OTHER_THREAD"))
        await engine.shutdown()
    }

    @Test func chatExportsExcludeOtherChatsAndPreserveMessages() throws {
        let chat = ResourceNode(id: "chat", title: "Export me", content: .conversation)
        let question = ResourceNode(id: "q", parentID: chat.id, title: "Question", content: .message(role: .user, body: "My question"))
        let answer = ResourceNode(id: "a", parentID: question.id, title: "Answer", content: .message(role: .assistant, body: "My answer"))
        let other = ResourceNode(id: "other", title: "Other", content: .message(role: .user, body: "UNRELATED"))
        let snapshot = WorkspaceSnapshot(nodes: [chat, question, answer, other])
        let json = try ConversationExport.data(root: chat, snapshot: snapshot, format: .json)
        let document = try WireCodec.decoder().decode(ConversationDocument.self, from: json)
        #expect(document.messages.map(\.text) == ["My question", "My answer"])
        let markdown = String(decoding: try ConversationExport.data(root: chat, snapshot: snapshot, format: .markdown), as: UTF8.self)
        #expect(markdown.contains("# Export me") && markdown.contains("My answer"))
        #expect(!markdown.contains("UNRELATED"))
    }

    @Test func folderClicksExpandOnceAndOpenOnDoubleClick() {
        let folder = ResourceNode(title: "Folder", content: .directory(path: "/tmp"))
        let file = ResourceNode(title: "File", content: .artifact(path: "/tmp/file"))
        #expect(TreeNavigation.click(node: folder, count: 1) == .toggle)
        #expect(TreeNavigation.click(node: folder, count: 2) == .open)
        #expect(TreeNavigation.click(node: folder, count: 1, modified: true) == .select)
        #expect(TreeNavigation.click(node: file, count: 1) == .select)
    }
}
