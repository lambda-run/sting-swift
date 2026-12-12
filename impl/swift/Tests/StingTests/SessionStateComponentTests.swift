import Testing
import StingProtocol
import StingRender

struct SessionStateComponentTests {
    @Test func commandSessionsKeepExistingOutputAndOfferOwnedInputWhenEmpty() {
        var shell = ResourceNode(id: "shell", title: "Terminal", content: .process(command: ""))
        shell.execution = ProcessExecution(targetID: nil, directory: "/tmp", isSession: true)
        let owner = PaneControlTarget("terminal", shell.id)
        var list = DisplayList(width: 420, height: 300)
        RendererRegistry().draw(
            shell, snapshot: .init(nodes: [shell]), in: Rect(0, 0, 420, 300), scroll: 0,
            owner: owner.encoded, into: &list)
        #expect(
            list.hits.contains {
                $0.action == .sessionCompose && $0.accessibility.label == "Write a command"
                    && $0.value == owner.encoded
            })
        shell.output = "Existing terminal output."
        list = DisplayList(width: 420, height: 300)
        RendererRegistry().draw(
            shell, snapshot: .init(nodes: [shell]), in: Rect(0, 0, 420, 300), scroll: 0,
            owner: owner.encoded, into: &list)
        #expect(!list.hits.contains { $0.action == .sessionCompose })
        #expect(list.textDocuments.contains { $0.text.contains(shell.output) })
    }

    @Test func offscreenRecoveryCannotReceiveAnAction() {
        var list = DisplayList(width: 160, height: 80)
        UISessionState.draw(
            in: Rect(200, 200, 420, 300), owner: PaneControlTarget("pane", "chat"), into: &list)
        #expect(list.hits.isEmpty)
    }

    @Test(arguments: [
        Rect(17, 23, 420, 300), Rect(17, 23, 180, 100), Rect(17, 23, 120, 68), Rect(17, 23, 52, 32),
    ])
    func emptySessionsHaveBoundedMeaningfulRecovery(rect: Rect) throws {
        let owner = PaneControlTarget("pane\nwith quote\"", "conversation")
        for kind in [UISessionState.Kind.conversation, .shell] {
            var list = DisplayList(width: 500, height: 400)
            UISessionState.draw(kind, in: rect, owner: owner, focused: true, into: &list)
            for hit in list.hits { #expect(rect.contains(hit.rect)) }
            let title = kind == .shell ? "Session ready" : "Start a conversation"
            #expect(
                list.hits.contains { $0.action == .feedbackStatus && $0.value.hasPrefix(title) })
            if rect.width >= 120 && rect.height >= 68 {
                let action = try #require(list.hits.first { $0.action == .sessionCompose })
                #expect(PaneControlTarget.decode(action.value) == owner)
                #expect(
                    action.accessibility.label
                        == (kind == .shell ? "Write a command" : "Write a message"))
                #expect(
                    list.hit(x: action.rect.x + 1, y: action.rect.y + 1)?.action == .sessionCompose)
            } else {
                #expect(!list.hits.contains { $0.action == .sessionCompose })
            }
        }
    }

    @Test func conversationRecoveryUsesTheSameDestinationThroughPreparation() async throws {
        let root = ResourceNode(id: "chat", title: "Planning", content: .conversation)
        let data = WorkspaceSnapshot(nodes: [root]), owner = PaneControlTarget("main", root.id),
            rect = Rect(0, 0, 420, 300)
        var natural = DisplayList(width: 420, height: 300), prepared = natural, standalone = natural
        RendererRegistry().draw(
            root, snapshot: data, in: rect, scroll: 0, owner: owner.encoded, into: &natural)
        let notebook = await NotebookPreparer().prepare(
            root: root, snapshot: data, index: WorkspaceIndex(data), width: 420)
        notebook.draw(snapshot: data, in: rect, scroll: 0, owner: owner, into: &prepared)
        UISessionState.draw(in: rect, into: &standalone)
        #expect(natural.hits.first { $0.action == .sessionCompose }?.value == owner.encoded)
        #expect(prepared.hits.first { $0.action == .sessionCompose }?.value == owner.encoded)
        #expect(!standalone.hits.contains { $0.action == .sessionCompose })
    }

    @Test func populatedConversationsKeepTheirTranscriptInsteadOfAnEmptyAction() {
        let root = ResourceNode(id: "chat", title: "Planning", content: .conversation)
        let message = ResourceNode(
            id: "reply", parentID: root.id, title: "Assistant",
            content: .message(role: .assistant, body: "Here is your plan."))
        let snapshot = WorkspaceSnapshot(nodes: [root, message])
        var list = DisplayList(width: 420, height: 300)
        Notebook(root: root, snapshot: snapshot).draw(
            snapshot: snapshot, in: Rect(0, 0, 420, 300), scroll: 0,
            owner: PaneControlTarget("main", root.id), into: &list)
        #expect(!list.hits.contains { $0.action == .sessionCompose })
        #expect(list.textDocuments.contains { $0.text.contains("Here is your plan.") })
    }
}
