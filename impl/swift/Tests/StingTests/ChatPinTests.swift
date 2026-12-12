import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingRender

struct ChatPinTests {
    @Test func userPinsAndDismissalsSurviveRestartAndOverrideAutomaticChoices() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        let root = try #require(await engine.snapshot().primaryWorkspace?.id)
        let chat = try #require(
            await engine.send(.create(parentID: root, title: "Chat", content: .conversation)))
        let first = try #require(
            await engine.send(
                .create(
                    parentID: chat, title: "Plan",
                    content: .message(role: .assistant, body: "First plan"))))
        let second = try #require(
            await engine.send(
                .create(parentID: chat, title: "Reference", content: .note(body: "Reference"))))
        _ = try await engine.send(.setChatPin(id: first, pinned: true, automatic: true))
        _ = try await engine.send(.setChatPin(id: second, pinned: true, automatic: true))
        #expect(await engine.snapshot().node(first)?.chatPin == nil)
        #expect(await engine.snapshot().node(second)?.chatPin?.source == .assistant)
        _ = try await engine.send(.setChatPin(id: second, pinned: true))
        await #expect(throws: (any Error).self) {
            _ = try await engine.send(.setChatPin(id: second, pinned: false, automatic: true))
        }
        _ = try await engine.send(.setChatPin(id: first, pinned: false))
        await #expect(throws: (any Error).self) {
            _ = try await engine.send(.setChatPin(id: first, pinned: true, automatic: true))
        }
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: file)
        #expect(await restored.snapshot().node(second)?.chatPin?.source == .user)
        #expect(await restored.snapshot().node(first)?.chatPin?.source == .dismissed)
        _ = try await restored.send(.setChatPin(id: first, pinned: true))
        #expect(await restored.snapshot().node(first)?.chatPin?.source == .user)
        await restored.shutdown()
    }
    @Test func automaticPinToolIsScopedToCallingChat() async throws {
        let engine = try WorkspaceEngine()
        let root = try #require(await engine.snapshot().primaryWorkspace?.id)
        let chat = try #require(
            await engine.send(.create(parentID: root, title: "Here", content: .conversation)))
        let other = try #require(
            await engine.send(.create(parentID: root, title: "Elsewhere", content: .conversation)))
        let output = try #require(
            await engine.send(.create(parentID: chat, title: "Plan", content: .note(body: "Plan"))))
        let foreign = try #require(
            await engine.send(
                .create(parentID: other, title: "Other plan", content: .note(body: "Other"))))
        let registry = try await engine.actionRegistry(authorize: { _, _, _ in true })
        let context = ActionContext(workspaceID: root, origin: .model, ownerID: chat)
        func pin(_ id: String, _ resource: String) -> ActionCall {
            .init(
                id: id, name: "chat_pin",
                arguments: ["resourceID": .string(resource), "pinned": .bool(true)])
        }
        #expect(!(await registry.invoke(pin("local", output), context: context)).isError)
        #expect((await registry.invoke(pin("foreign", foreign), context: context)).isError)
        _ = try await engine.send(.setChatPin(id: output, pinned: false))
        #expect((await registry.invoke(pin("dismissed", output), context: context)).isError)
        #expect(await engine.snapshot().node(foreign)?.chatPin == nil)
        await engine.shutdown()
    }
    @Test func pinnedOutputStaysFixedWhileTranscriptScrollsAndControlsTargetOriginal() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var pin = ResourceNode(
            id: "live", parentID: root.id, title: "top", content: .process(command: "top"),
            status: .running, output: "Processes: 12\nCPU usage: 5%")
        pin.execution = .init(targetID: nil, directory: "/tmp", sessionID: "shell")
        pin.chatPin = ChatPin(.user)
        let nodes =
            [root, pin]
            + (0..<30).map {
                ResourceNode(
                    id: "m\($0)", parentID: root.id, title: "Message",
                    content: .message(role: .assistant, body: "More content \($0)"))
            }
        let snapshot = WorkspaceSnapshot(nodes: nodes),
            notebook = Notebook(root: root, snapshot: snapshot)
        func frame(_ scroll: Double) -> DisplayList {
            var list = DisplayList(width: 600, height: 500)
            notebook.draw(
                snapshot: snapshot, in: Rect(0, 0, 600, 500), scroll: scroll,
                owner: .init("main", root.id), into: &list)
            return list
        }
        let start = frame(0), scrolled = frame(300)
        let original = try #require(
            start.hits.first { $0.action == .chatOutputOpen && $0.value == pin.id })
        let fixed = try #require(
            scrolled.hits.first { $0.action == .chatOutputOpen && $0.value == pin.id })
        #expect(original.rect == fixed.rect)
        #expect(scrolled.hits.contains { $0.action == .chatPinToggle && $0.value == pin.id })
        let transcript = try #require(scrolled.textDocuments.first { $0.id == "transcript:chat" })
        #expect(transcript.viewport.y == 175)
        #expect(transcript.lines.allSatisfy { $0.rect.y + $0.rect.height >= transcript.viewport.y })
        #expect(
            scrolled.terminalViewports?.contains { $0.resourceID == pin.id && $0.priority == 2 }
                == true)
    }
    @Test func switchingPinsAndDedicatedPaneResizeOwnership() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var first = ResourceNode(
            id: "one", parentID: root.id, title: "One", content: .process(command: "top"),
            status: .running)
        first.execution = .init(targetID: nil, directory: "/", sessionID: "shell")
        first.chatPin = ChatPin(.assistant)
        var second = ResourceNode(
            id: "two", parentID: root.id, title: "Two", content: .note(body: "Reference"))
        second.chatPin = ChatPin(.user)
        let snapshot = WorkspaceSnapshot(nodes: [root, first, second])
        var frame = DisplayList(width: 500, height: 400)
        Notebook(root: root, snapshot: snapshot).draw(
            snapshot: snapshot, in: Rect(0, 0, 500, 400), scroll: 0, owner: .init("main", root.id),
            selectedPinID: first.id, into: &frame)
        let next = try #require(frame.hits.first { $0.action == .chatPinSelect })
        #expect(PaneControlTarget.decode(next.value) == PaneControlTarget("main", second.id))
        let dedicated = TerminalViewport(first.id, in: Rect(0, 0, 1000, 600), priority: 3)
        let owners = TerminalViewport.owners(
            (frame.terminalViewports ?? []) + [dedicated], snapshot: snapshot)
        #expect(owners["shell"]?.size == dedicated.size)
        #expect(TerminalSize.fitting(width: .infinity, height: 500) == .initial)
        var narrow = DisplayList(width: 180, height: 400)
        _ = ChatPinLayout.draw(
            [first, second], snapshot: snapshot, selectedID: first.id, owner: "main",
            in: Rect(0, 0, 180, 400), into: &narrow)
        #expect(narrow.hits.contains { $0.action == .chatPinSelect })
        #expect(narrow.hits.contains { $0.action == .chatPinToggle })
        #expect(narrow.hits.contains { $0.action == .chatOutputOpen })
        let size = TerminalSize.fitting(width: 1000, height: 600)
        #expect(Double(size.rows + 1) * 20 + 16 <= 600)
    }
}
