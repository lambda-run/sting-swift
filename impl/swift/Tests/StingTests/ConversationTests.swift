import Testing
import Foundation
import StingProtocol
import StingRuntime
import StingProviders

struct ConversationTests {
    @Test func indexedExportKeepsImplicitAndNestedConversationBoundaries() throws {
        let implicit = ResourceNode(
            id: "implicit", title: "Question", content: .message(role: .user, body: "Root"))
        let answer = ResourceNode(
            id: "answer", parentID: implicit.id, title: "Answer",
            content: .message(role: .assistant, body: "Reply"))
        let folder = ResourceNode(
            id: "folder", parentID: answer.id, title: "Folder", content: .folder)
        let nested = ResourceNode(
            id: "nested", parentID: folder.id, title: "Nested chat", content: .conversation)
        let nestedMessage = ResourceNode(
            id: "nested-message", parentID: nested.id, title: "Nested question",
            content: .message(role: .user, body: "Separate"))
        // Children can precede parents in a valid saved snapshot.
        let snapshot = WorkspaceSnapshot(nodes: [nestedMessage, answer, nested, folder, implicit])
        try snapshot.validate()
        let index = WorkspaceIndex(snapshot)
        let roots = ConversationDocument.roots(in: snapshot, index: index)
        #expect(roots.map(\.id) == ["nested", "implicit"])
        let rootDoc = ConversationDocument.make(
            root: implicit, snapshot: snapshot, index: index, roots: roots)
        #expect(rootDoc.messages.map(\.id) == ["answer", "implicit"])
        #expect(rootDoc.childConversationIDs == ["nested"])
        #expect(rootDoc.parentConversationID == nil)
        let nestedDoc = ConversationDocument.make(
            root: nested, snapshot: snapshot, index: index, roots: roots)
        #expect(nestedDoc.parentConversationID == "implicit")
        #expect(nestedDoc.messages.map(\.id) == ["nested-message"])
        #expect(nestedDoc.childConversationIDs.isEmpty)
        #expect(ConversationDocument.makeAll(in: snapshot, index: index, roots: roots)
            == [implicit.id: rootDoc, nested.id: nestedDoc])
    }
    @Test func canonicalDocumentPreservesBranchesAndNestedChats() throws {
        let root = ResourceNode(id: "chat", title: "Root chat", content: .conversation)
        let user = ResourceNode(
            id: "u", parentID: "chat", title: "Question",
            content: .message(role: .user, body: "Hello"))
        let a = ResourceNode(
            id: "a", parentID: "u", title: "Answer", content: .message(role: .assistant, body: "Hi")
        )
        let sibling = ResourceNode(
            id: "b", parentID: "u", title: "Alternative",
            content: .message(role: .assistant, body: "Other"))
        let sub = ResourceNode(id: "sub", parentID: "a", title: "Sub chat", content: .conversation)
        let nested = ResourceNode(
            id: "n", parentID: "sub", title: "Nested",
            content: .message(role: .user, body: "Different thread"))
        let snapshot = WorkspaceSnapshot(nodes: [root, user, a, sibling, sub, nested])
        let doc = ConversationDocument.make(root: root, snapshot: snapshot)
        #expect(doc.branch(endingAt: "a").map(\.id) == ["u", "a"])
        #expect(!doc.messages.contains(where: { $0.id == "n" }))
        #expect(doc.childConversationIDs == ["sub"])
        #expect(
            ConversationDocument.make(root: sub, snapshot: snapshot).parentConversationID == "chat")
        let data = try WireCodec.encoder().encode(doc)
        let restored = try WireCodec.decoder().decode(ConversationDocument.self, from: data)
        #expect(try WireCodec.encoder().encode(restored) == data)
        #expect(restored.messages.map(\.text) == doc.messages.map(\.text))
    }
    @Test func runtimeSavesConversationDocumentsAlongsideSnapshot() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try WorkspaceEngine(file: directory.appendingPathComponent("workspace.json"))
        let chat = try #require(
            await engine.send(.create(parentID: nil, title: "My chat", content: .conversation)))
        _ = try await engine.send(.send(parentID: chat, text: "Saved locally"))
        let files =
            FileManager.default.enumerator(
                at: directory.appendingPathComponent("conversations"),
                includingPropertiesForKeys: nil)!.allObjects as! [URL]
        let file = try #require(files.first(where: { $0.lastPathComponent == "conversation.json" }))
        let doc = try WireCodec.decoder().decode(
            ConversationDocument.self, from: Data(contentsOf: file))
        #expect(doc.messages.map(\.text) == ["Saved locally"])
        let messages = directory.appendingPathComponent("chats")
            .appendingPathComponent(ConversationStorage.directoryName(for: chat))
            .appendingPathComponent("msgs/messages.json")
        let savedMessages = try WireCodec.decoder().decode(
            [ConversationDocument.Message].self, from: Data(contentsOf: messages))
        #expect(savedMessages.map(\.text) == ["Saved locally"])
        let base = EditableDocument(resourceID: chat, originalText: String(decoding: try Data(contentsOf: file), as: UTF8.self),
            path: nil, conversationJSON: true)
        var invalid = doc
        invalid.messages[0].content[0].text = "Uncommitted"
        invalid.messages[0].role = .system
        await #expect(throws: WorkspaceError.self) {
            try await engine.saveDocument(base, text: String(decoding: try invalid.jsonData(), as: UTF8.self))
        }
        #expect(await engine.snapshot().node(doc.messages[0].id)?.content.text == "Saved locally")
        var edited = doc
        edited.messages[0].content[0].text = "Edited in JSON"
        let saved = try await engine.saveDocument(base, text: String(decoding: try edited.jsonData(), as: UTF8.self))
        #expect(await engine.snapshot().node(doc.messages[0].id)?.content.text == "Edited in JSON")
        #expect(saved.originalText == String(decoding: try Data(contentsOf: file), as: UTF8.self))
        await #expect(throws: WorkspaceError.self) {
            try await engine.saveDocument(base, text: base.originalText)
        }
        await engine.shutdown()
    }
    @Test func apiTranslationsKeepSystemInstructionsOutOfClaudeTurns() throws {
        let turns = [
            ChatTurn(role: .system, content: "Be precise"), ChatTurn(role: .user, content: "Hi"),
            ChatTurn(role: .user, content: "Context"),
        ]
        let claude =
            try JSONSerialization.jsonObject(
                with: ModelRequestBody.encode(turns, model: "model", style: .anthropic))
            as! [String: Any]
        #expect(claude["system"] as? String == "Be precise")
        let messages = try #require(claude["messages"] as? [[String: Any]])
        let blocks = try #require(messages.first?["content"] as? [[String: String]])
        #expect(messages.count == 1 && blocks.compactMap { $0["text"] } == ["Hi", "Context"])
        let responses =
            try JSONSerialization.jsonObject(
                with: ModelRequestBody.encode(turns, model: "model", style: .responses))
            as! [String: Any]
        #expect(responses["messages"] == nil)
        #expect((responses["input"] as! [[String: String]])[0]["role"] == "system")
    }
    @Test func folderIdentitySurvivesRenameAndExternalEditsAreProtected() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try WorkspaceEngine(file: directory.appendingPathComponent("workspace.json"))
        let chat = try #require(
            await engine.send(.create(parentID: nil, title: "Original", content: .conversation)))
        let folder = directory.appendingPathComponent("conversations")
        func documents() -> [URL] {
            (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects
                as? [URL] ?? []).filter { $0.lastPathComponent == "conversation.json" }
        }
        let path = try #require(documents().first)
        _ = try await engine.send(.rename(id: chat, title: "Renamed"))
        #expect(documents() == [path])
        var data = try WireCodec.decoder().decode(
            ConversationDocument.self, from: Data(contentsOf: path))
        data.title = "External edit"
        let external = try WireCodec.encoder().encode(data)
        try external.write(to: path, options: .atomic)
        _ = try await engine.send(.send(parentID: chat, text: "New message"))
        #expect(try Data(contentsOf: path) == external)
        #expect(await engine.lastError()?.contains("External edits found") == true)
    }

}
