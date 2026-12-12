import Foundation
import Testing
import StingProtocol
import StingRender
import StingRuntime

struct ActionPresentationTests {
    @Test(arguments: [180.0, 240, 420, 760])
    func detailCardsKeepTitleStatusAndRawButtonSeparateAtNarrowWidths(width: Double) throws {
        let target = ResourceNode(
            id: "machine", title: "Development machine", content: .machine(host: "localhost"))
        var action = ResourceNode(
            id: "receipt", title: "resource_list", content: .message(role: .tool, body: ""),
            status: .complete)
        action.actionCall = ActionCall(
            id: "call", name: "resource_list", arguments: ["resourceID": .string(target.id)])
        action.actionResult = ActionResult(
            callID: "call",
            content: .object([
                "children": .array([
                    .object([
                        "id": .string(target.id), "title": .string(target.title),
                        "kind": .string("machine"), "status": .string("offline"),
                    ])
                ])
            ]))
        let snapshot = WorkspaceSnapshot(nodes: [target, action]),
            value = ActionPresentation(node: action, snapshot: snapshot),
            renderer = ActionRenderer()
        let cardWidth = width - 24, header = cardWidth < 200 ? 140.0 : cardWidth < 400 ? 108 : 76,
            rowHeight = cardWidth < 400 ? 44.0 : 40
        #expect(
            renderer.height(value, width: cardWidth) == header + Double(value.rows.count)
                * rowHeight + 8)
        var frame = DisplayList(width: width, height: 500)
        renderer.draw(
            node: action, snapshot: snapshot, in: Rect(0, 0, width, 500), scroll: 0, into: &frame)
        let raw = try #require(frame.hits.first { $0.action == .actionRaw })
        #expect(
            raw.value == action.id && raw.accessibility.label == "Open raw JSON for " + value.title)
        #expect(raw.rect.x >= 28 && raw.rect.x + raw.rect.width <= width - 12)
        let title = try #require(
            frame.commands.compactMap { command -> Rect? in
                if case .text(let rect, let text, _, _, _) = command, text == value.title {
                    return rect
                }
                return nil
            }.first)
        #expect(title.width >= 100)
        let status = try #require(
            frame.commands.compactMap { command -> Rect? in
                if case .text(let rect, let text, _, _, _) = command, text == value.status.title {
                    return rect
                }
                return nil
            }.first)
        #expect(title.y + title.height <= raw.rect.y || title.x + title.width <= raw.rect.x)
        if cardWidth >= 400 {
            let marker = try #require(
                frame.commands.compactMap { command -> Rect? in
                    if case .icon(let rect, .check, _) = command { return rect }
                    return nil
                }.first)
            #expect(title.x + title.width + 8 <= marker.x)
        }
        #expect(status.y + status.height <= raw.rect.y || status.x + status.width <= raw.rect.x)
        #expect(
            frame.hit(x: raw.rect.x + raw.rect.width / 2, y: raw.rect.y + raw.rect.height / 2)?
                .action == .actionRaw)
        #expect(
            frame.hits.contains {
                $0.action == .feedbackStatus
                    && $0.accessibility.label?.contains(value.status.title) == true
            })
        let resource = try #require(frame.hits.first { $0.action == .actionResource })
        #expect(
            resource.value == target.id
                && resource.accessibility.label?.contains(target.title) == true)
        #expect(resource.rect.y >= 12 + header - 3)
        #expect(resource.rect.height == rowHeight - 2)
        if cardWidth < 400 {
            let rowTitle = try #require(
                frame.commands.compactMap { command -> Rect? in
                    if case .text(let rect, let text, _, _, _) = command, text == target.title {
                        return rect
                    }
                    return nil
                }.first)
            #expect(rowTitle.width == cardWidth - 32)
        }
        var scrolled = DisplayList(width: width, height: 64)
        renderer.draw(
            node: action, snapshot: snapshot, in: Rect(0, 0, width, 64), scroll: 80, into: &scrolled
        )
        #expect(scrolled.hits.allSatisfy { $0.rect.y >= 0 && $0.rect.y + $0.rect.height <= 64 })
        #expect(scrolled.hits.allSatisfy { $0.rect.width > 0 && $0.rect.height > 0 })
    }
    @Test func actionCardClockOnlyRunsForVisibleRunningReceipt() {
        var action = ResourceNode(
            id: "work", title: "tool", content: .message(role: .tool, body: ""), status: .running)
        for status in [NodeStatus.running, .failed, .complete] {
            action.status = status
            let snapshot = WorkspaceSnapshot(nodes: [action])
            var frame = DisplayList(width: 240, height: 300)
            ActionRenderer().draw(
                node: action, snapshot: snapshot, in: Rect(0, 0, 240, 300), scroll: 0, into: &frame)
            #expect(LoadingIndicatorPainter.apply(to: &frame, at: 1) == (status == .running))
            #expect(!LoadingIndicatorPainter.apply(to: &frame, at: 1, reduceMotion: true))
        }
    }
    @Test func threadReceiptLinksTheChildAndSeparatesCreationFromCompletion() {
        let parent = ResourceNode(
            id: "orchestrator", title: "Workspace orchestrator", content: .conversation)
        let child = ResourceNode(
            id: "child", parentID: parent.id, title: "SSH investigation", content: .conversation)
        var operation = ResourceNode(
            id: "work", parentID: child.id, title: "Investigating",
            content: .message(role: .assistant, body: ""), status: .running)
        var action = ResourceNode(
            title: "Create conversation", content: .message(role: .tool, body: ""))
        action.actionCall = .init(
            id: "create", name: "conversation_create",
            arguments: ["resourceID": .string(""), "title": .string(child.title)])
        action.actionResult = .init(
            callID: "create",
            content: .object([
                "resourceID": .string(child.id), "operationID": .string(operation.id),
                "status": .string("started"),
            ]))
        var receipt = ActionPresentation(
            node: action, snapshot: .init(nodes: [parent, child, operation]))
        #expect(receipt.rows.first?.resourceID == child.id)
        #expect(receipt.rows.contains { $0.detail == parent.title })
        #expect(receipt.status == .operation(.running))
        #expect(receipt.text == "Initial request started.")
        operation.status = .complete
        receipt = ActionPresentation(
            node: action, snapshot: .init(nodes: [parent, child, operation]))
        #expect(receipt.text == "Initial request completed.")
        action.actionResult = .init(
            callID: "create",
            content: .object([
                "resourceID": .string(child.id),
                "status": .string("created; initial message failed"),
                "output": .string("Model unavailable"),
            ]))
        receipt = ActionPresentation(node: action, snapshot: .init(nodes: [parent, child]))
        #expect(receipt.status == .operation(.failed))
        #expect(receipt.rows.first?.resourceID == child.id)
    }

    @Test func resourceResultRendersRowsAndKeepsJSONInExplicitRawView() throws {
        let machine = ResourceNode(
            id: "private-id", title: "This Mac", content: .machine(host: "localhost"))
        let chat = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var action = ResourceNode(
            id: "action", parentID: chat.id, title: "resource_list",
            content: .message(role: .tool, body: "resource_list"), status: .complete)
        action.actionCall = ActionCall(
            id: "call-secret-id", name: "resource_list",
            arguments: ["resourceID": .string(machine.id)])
        action.actionResult = ActionResult(
            callID: "call-secret-id",
            content: .object([
                "children": .array([
                    .object([
                        "id": .string(machine.id), "title": .string(machine.title),
                        "kind": .string("machine"), "status": .string("idle"),
                    ])
                ]), "truncated": .bool(false),
            ]))
        action.output = ActionPresentation.raw(action)
        let snapshot = WorkspaceSnapshot(nodes: [chat, machine, action])
        var natural = DisplayList(width: 600, height: 500)
        RendererRegistry().draw(
            chat, snapshot: snapshot, in: Rect(0, 0, 600, 500), scroll: 0, into: &natural)
        #expect(natural.hits.contains { $0.action == .activityGroup })
        #expect(!natural.hits.contains { $0.action == .actionRaw || $0.action == .actionResource })
        var state = ActivityViewState()
        state.expandedGroups.insert(action.id)
        state.expandedItems.insert(action.id)
        natural = DisplayList(width: 600, height: 500)
        RendererRegistry(activityState: state).draw(
            chat, snapshot: snapshot, in: Rect(0, 0, 600, 500), scroll: 0, into: &natural)
        let strings = natural.commands.compactMap {
            if case .text(_, let text, _, _, _) = $0 { return text }
            return nil
        }
        #expect(strings.contains("List resources") && strings.contains("This Mac"))
        #expect(!strings.joined().contains("call-secret-id"))
        #expect(natural.hits.contains { $0.action == .actionResource && $0.value == machine.id })
        #expect(natural.hits.contains { $0.action == .actionRaw })
        #expect(ActionPresentation.raw(action).contains("call-secret-id"))
        var scrolled = DisplayList(width: 600, height: 120)
        RendererRegistry(activityState: state).draw(
            chat, snapshot: snapshot, in: Rect(0, 0, 600, 120), scroll: 95, into: &scrolled)
        #expect(scrolled.hits.allSatisfy { $0.rect.y >= 0 && $0.rect.y + $0.rect.height <= 120 })
    }
    @Test func commandResultUsesExecutionStatusAndNaturalLanguageStaysAMessage() {
        var command = ResourceNode(
            id: "cmd", title: "ls", content: .process(command: "ls"), status: .running)
        var action = ResourceNode(
            title: "command_run", content: .message(role: .tool, body: ""), status: .complete)
        action.actionCall = ActionCall(
            id: "call", name: "command_run", arguments: ["command": .string("ls")])
        action.actionResult = ActionResult(
            callID: "call", content: .object(["operationID": .string(command.id)]))
        #expect(
            ActionPresentation(node: action, snapshot: .init(nodes: [command])).status
                == .operation(.running))
        command.status = .failed
        #expect(
            ActionPresentation(node: action, snapshot: .init(nodes: [command])).status
                == .operation(.failed))
        #expect(InputRouter.route("why di d thi sexit") == .model)
        #expect(InputRouter.route("ls") == .shell)
        #expect(InputRouter.route("!custom_alias") == .shell)
        #expect(
            (try? CommandRegistry(definitions: CommandRegistry.catalog))?.resolve(
                "n", scope: .normal) == .notifications)
    }
    @Test func sessionSurfaceKeepsInputWithItsHistoryAndReservesSpace() throws {
        let chat = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var shell = ResourceNode(
            id: "shell", parentID: chat.id, title: "Bash", content: .process(command: "Bash"),
            status: .running)
        shell.execution = ProcessExecution(targetID: nil, directory: "/tmp", isSession: true)
        var command = ResourceNode(
            id: "cmd", parentID: shell.id, title: "ls", content: .process(command: "ls"),
            status: .complete)
        command.output = "project\n"
        command.execution = ProcessExecution(targetID: nil, directory: "/tmp", sessionID: shell.id)
        let user = ResourceNode(
            id: "user", parentID: chat.id, title: "Explain",
            content: .message(role: .user, body: "Explain"))
        let reply = ResourceNode(
            id: "reply", parentID: user.id, title: "Answer",
            content: .message(role: .assistant, body: "Answer"))
        let snapshot = WorkspaceSnapshot(nodes: [chat, shell, command, user, reply])
        let terminal = try #require(SessionSurface(submittedID: command.id, snapshot: snapshot))
        #expect(terminal.resourceID == chat.id && terminal.inputID == shell.id)
        let conversation = try #require(
            SessionSurface(submittedID: reply.id, snapshot: snapshot, continuing: terminal))
        #expect(conversation.resourceID == terminal.resourceID && conversation.inputID == reply.id)
        #expect(conversation.shellID == shell.id)
        var state = CanvasState()
        state.inputHeights["main"] = 142
        state.activityState.expandedGroups.insert(command.id)
        state.activityState.expandedItems.insert(command.id)
        state.panes = state.panes.binding("main", to: shell.id)
        let layout = WorkspaceLayout()
        let workspace = layout.workspaceRect(
            width: 900, height: 700, sidebar: state.sidebar,
            sidebarWidth: state.sidebarWidth, paneGap: state.paneGap,
            outerPadding: state.outerPadding,
            sidebarPlacement: state.sidebarPlacement)
        let frames = state.panes.frames(in: workspace)
        #expect(frames["inspector"]?.height == workspace.height)
        let list = layout.draw(
            snapshot: snapshot, state: state, width: 900, height: 700, frames: frames)
        let content = WorkspaceStyle.content(
            try #require(frames["main"]), gap: state.paneGap,
            workspace: workspace, edgeInsets: state.surfaceInsets)
        let transcript = SessionLayout(content: content, inputHeight: 142).transcript
        #expect(!list.textDocuments.isEmpty)
        #expect(list.textDocuments.allSatisfy { $0.viewport == transcript })
    }
}
