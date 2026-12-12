import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingProviders

private struct ThreadLaunchModel: ModelProvider {
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            if messages.last?.content == "Create and investigate" {
                continuation.yield(
                    .toolCall(
                        ActionCall(
                            id: "create-ssh-thread", name: "conversation_create",
                            arguments: [
                                "resourceID": .string(""), "title": .string("SSH investigation"),
                                "text": .string("Check this remote directory"),
                            ])))
            } else if messages.last?.role == .tool {
                continuation.yield(.text("Investigation started."))
            } else {
                continuation.yield(.text(messages.first?.content ?? "Missing execution context"))
            }
            continuation.finish()
        }
    }
}

struct ConversationPlacementTests {
    @Test func selectionDeterminesThreadParent() {
        let workspace = ResourceNode(id: "workspace", title: "Workspace", content: .workspace)
        let machine = ResourceNode(
            id: "machine", parentID: workspace.id, title: "Mac",
            content: .machine(host: "localhost"))
        let chat = ResourceNode(
            id: "orchestrator", parentID: workspace.id, title: "Workspace orchestrator",
            content: .conversation)
        let question = ResourceNode(
            id: "question", parentID: chat.id, title: "Question",
            content: .message(role: .user, body: "New thread"))
        let answer = ResourceNode(
            id: "answer", parentID: question.id, title: "Answer",
            content: .message(role: .assistant, body: ""))
        let child = ResourceNode(
            id: "child", parentID: chat.id, title: "Child", content: .conversation)
        let childAnswer = ResourceNode(
            id: "child-answer", parentID: child.id, title: "Reply",
            content: .message(role: .assistant, body: ""))
        let snapshot = WorkspaceSnapshot(nodes: [
            workspace, machine, chat, question, answer, child, childAnswer,
        ])
        #expect(ConversationPlacement.parent(selectedID: nil, snapshot: snapshot) == workspace.id)
        #expect(
            ConversationPlacement.parent(selectedID: "stale", snapshot: snapshot) == workspace.id)
        #expect(
            ConversationPlacement.parent(selectedID: machine.id, snapshot: snapshot) == machine.id)
        #expect(ConversationPlacement.parent(selectedID: chat.id, snapshot: snapshot) == chat.id)
        #expect(ConversationPlacement.parent(selectedID: answer.id, snapshot: snapshot) == chat.id)
        #expect(
            ConversationPlacement.parent(selectedID: childAnswer.id, snapshot: snapshot) == child.id
        )
    }

    @Test func createActionUsesCallingConversationAndAllowsExplicitDestination() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let chat = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Workspace orchestrator", content: .conversation)))
        let question = try #require(
            await engine.send(
                .create(
                    parentID: chat, title: "Question",
                    content: .message(role: .user, body: "Create a thread"))))
        let answer = try #require(
            await engine.send(
                .create(
                    parentID: question, title: "Answer",
                    content: .message(role: .assistant, body: ""))))
        let folder = try #require(
            await engine.send(.create(parentID: workspace, title: "Project", content: .folder)))
        let registry = try await engine.actionRegistry { _, _, _ in true }
        for (requested, owner, override, expected) in [
            ("", answer, nil, chat), (workspace, answer, nil, workspace), (chat, answer, nil, chat),
            (folder, answer, nil, folder), ("", nil, nil, workspace),
            ("", answer, workspace, workspace),
        ] as [(String, String?, String?, String)] {
            let result = await registry.invoke(
                ActionCall(
                    id: UUID().uuidString, name: BuiltinAction.conversationCreate.rawValue,
                    arguments: ["resourceID": .string(requested), "title": .string("Child thread")]),
                context: ActionContext(
                    workspaceID: workspace, origin: .model, ownerID: owner,
                    conversationParentID: override))
            #expect(!result.isError)
            guard case .object(let fields) = result.content else {
                Issue.record("Expected created conversation")
                continue
            }
            let id = try #require(fields["resourceID"]?.string)
            #expect(await engine.snapshot().node(id)?.parentID == expected)
        }
        await engine.shutdown()
    }

    @Test func initialMessageRunsInChildAndPreservesRemoteLocationAfterMove() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let host = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Server", content: .machine(host: "test-server"))))
        let folder = try #require(
            await engine.send(
                .create(parentID: host, title: "App", content: .directory(path: "/srv/app"))))
        let chat = try #require(
            await engine.send(
                .create(parentID: folder, title: "Remote conversation", content: .conversation)))
        await engine.configureModel(id: "thread-launch", provider: ThreadLaunchModel())
        // The synthetic model tests placement with authorization already granted.
        // Approval behavior has its own tests and must not leave this fixture waiting for a host.
        let reply = try #require(
            await engine.send(
                .send(
                    parentID: chat, text: "Create and investigate", providerID: "thread-launch",
                    approvalMode: .yolo)))
        for _ in 0..<300 {
            if await engine.snapshot().node(reply)?.status != .running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        var snapshot = await engine.snapshot()
        #expect(snapshot.node(reply)?.status == .complete)
        let child = try #require(
            snapshot.children(of: chat).first(where: { $0.title == "SSH investigation" }))
        let question = try #require(
            snapshot.children(of: child.id).first(where: {
                $0.content.text == "Check this remote directory"
            }))
        for _ in 0..<300 {
            snapshot = await engine.snapshot()
            if snapshot.children(of: question.id).first?.status != .running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let answer = try #require(snapshot.children(of: question.id).first)
        #expect(answer.status == .complete)
        #expect(answer.content.text.contains("Host: test-server"))
        #expect(answer.content.text.contains("Working directory on that host: /srv/app"))
        #expect(child.execution?.targetID == host)
        let registry = try await engine.actionRegistry { _, _, _ in true }
        let atRoot = await registry.invoke(
            .init(
                id: "root-remote", name: "conversation_create",
                arguments: [
                    "resourceID": .string(workspace), "title": .string("Root remote thread"),
                    "text": .null,
                ]),
            context: .init(
                workspaceID: workspace, origin: .model, ownerID: reply, executionTargetID: host))
        guard case .object(let fields) = atRoot.content else {
            Issue.record("Expected root thread")
            return
        }
        let rootChild = try #require(fields["resourceID"]?.string)
        #expect(await engine.snapshot().node(rootChild)?.parentID == workspace)
        #expect(await engine.snapshot().node(rootChild)?.execution?.targetID == host)
        #expect(await engine.snapshot().node(rootChild)?.execution?.directory == "/srv/app")
        _ = try await engine.send(.move(id: child.id, parentID: workspace))
        snapshot = await engine.snapshot()
        let location = try CommandLocation.validated(
            resourceID: child.id, index: WorkspaceIndex(snapshot), localFallback: "/local")
        #expect(location.host == "test-server" && location.directory == "/srv/app")
        // Losing the remote machine must fail closed, even though the child is now at the root.
        let removed = snapshot.descendants(of: host).union([host])
        snapshot.nodes.removeAll { removed.contains($0.id) }
        #expect(throws: WorkspaceError.self) {
            try CommandLocation.validated(
                resourceID: child.id, index: WorkspaceIndex(snapshot), localFallback: "/local")
        }
        await engine.shutdown()
    }

    @Test func legacySendWireFormatStillDecodesAndExplicitRootIsScoped() async throws {
        let legacy = Data(#"{"send":{"parentID":"chat","text":"Hello"}}"#.utf8)
        let command = try JSONDecoder().decode(WorkspaceCommand.self, from: legacy)
        guard case .send(let parent, let text, _, _, _, _, let destination) = command else {
            Issue.record("Expected send")
            return
        }
        #expect(parent == "chat" && text == "Hello" && destination == nil)
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let other = try #require(
            await engine.send(.create(parentID: nil, title: "Other workspace", content: .workspace))
        )
        await #expect(throws: WorkspaceError.self) {
            try await engine.send(
                .send(parentID: workspace, text: "Hello", conversationParentID: other))
        }
        await engine.shutdown()
    }

    @Test func missingModelDoesNotLeaveAnEmptyThreadWhenWorkWasRequested() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let before = await engine.snapshot().nodes.count
        let registry = try await engine.actionRegistry { _, _, _ in true }
        let result = await registry.invoke(
            .init(
                id: "no-model", name: "conversation_create",
                arguments: [
                    "resourceID": .string(""), "title": .string("Work"),
                    "text": .string("Investigate SSH"),
                ]), context: .init(workspaceID: workspace, origin: .model))
        #expect(result.isError)
        #expect(await engine.snapshot().nodes.count == before)
        await engine.shutdown()
    }

    @Test func createActionRejectsOwnerOutsideWorkspace() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let other = try #require(
            await engine.send(.create(parentID: nil, title: "Other", content: .workspace)))
        let registry = try await engine.actionRegistry { _, _, _ in true }
        let result = await registry.invoke(
            ActionCall(
                id: "outside", name: BuiltinAction.conversationCreate.rawValue,
                arguments: ["resourceID": .string(workspace), "title": .string("Child")]),
            context: ActionContext(workspaceID: workspace, origin: .model, ownerID: other))
        #expect(result.isError)
        #expect(await engine.snapshot().children(of: other).isEmpty)
        await engine.shutdown()
    }
}
