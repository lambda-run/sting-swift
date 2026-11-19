import Foundation
import Testing
import StingProtocol
import StingRender

struct ActivityPresentationTests {
    private func activity(_ statuses: [NodeStatus], declined: Bool = false) -> ActivityPresentation
    {
        var nodes = statuses.enumerated().map { i, status in
            ResourceNode(
                id: "activity.\(i)", title: "Action \(i+1)",
                content: .process(command: "command \(i+1)"), status: status)
        }
        if declined, !nodes.isEmpty {
            nodes[0].actionResult = ActionResult(
                callID: "denied", content: .string("Not allowed"), isError: true, failure: .denied)
        }
        return ActivityPresentation(nodes: nodes, snapshot: WorkspaceSnapshot(nodes: nodes))
    }
    @Test func groupFeedbackDistinguishesEveryRecordedStateAndMixedOutcomes() throws {
        let cases: [([NodeStatus], String, IconName, Ink)] = [
            ([.idle], "1 action · pending", .process, .muted),
            ([.running], "command 1", .spinner, .accent),
            ([.complete], "1 action completed", .check, .muted),
            ([.failed], "1 action needs attention", .warning, .danger),
            ([.cancelled], "1 action · stopped", .stop, .muted),
            ([.offline], "1 action · offline", .warning, .warning),
            ([.failed, .cancelled], "2 actions · 1 needs attention", .warning, .danger),
            ([.idle, .complete], "2 actions · pending", .process, .muted),
            ([.offline, .complete], "2 actions · offline", .warning, .warning),
            ([.running, .failed, .running], "command 3", .spinner, .accent),
            ([.complete, .complete], "2 actions completed", .check, .muted),
        ]
        for (statuses, summary, icon, ink) in cases {
            let model = activity(statuses)
            var list = DisplayList(width: 500, height: 200)
            model.draw(
                in: Rect(0, 0, 500, 36), viewport: Rect(0, 0, 500, 200), state: .init(), into: &list
            )
            #expect(model.summary == summary)
            let marker = try #require(
                list.commands.compactMap { command -> (IconName, Ink)? in
                    switch command {
                    case .icon(let r, let symbol, let tone),
                        .rotatedIcon(let r, let symbol, let tone, _):
                        return r.x == 4 ? (symbol, tone) : nil
                    default: return nil
                    }
                }.first)
            #expect(marker.0 == icon && marker.1 == ink)
            #expect(list.hits.first?.accessibilityLabel == "Expand activity: " + summary)
            #expect(list.hits.first?.accessibilityExpanded == false)
            #expect(list.hits.first?.rect.width == 500)
            #expect(LoadingIndicatorPainter.apply(to: &list, at: 1) == statuses.contains(.running))
        }
        let denied = activity([.complete, .cancelled], declined: true)
        var frame = DisplayList(width: 500, height: 200)
        denied.draw(
            in: Rect(0, 0, 500, 36), viewport: Rect(0, 0, 500, 200), state: .init(), into: &frame)
        #expect(denied.summary == "2 actions · 1 needs attention")
        #expect(
            frame.commands.contains {
                if case .icon(_, .warning, .warning) = $0 { return true }
                return false
            })
    }
    @Test func collapsedHeaderUsesSpaceOfHiddenGraphControlAndKeepsChevronGap() throws {
        let model = activity([.failed])
        for width in [180.0, 240, 600] {
            var frame = DisplayList(width: width, height: 100)
            model.draw(
                in: Rect(0, 0, width, 36), viewport: Rect(0, 0, width, 100), state: .init(),
                into: &frame)
            let label = try #require(
                frame.commands.compactMap { command -> Rect? in
                    if case .text(let rect, let text, _, _, _) = command, text == model.summary {
                        return rect
                    }
                    return nil
                }.first)
            #expect(label.width == width - 54)
            let chevron = try #require(
                frame.commands.compactMap { command -> Rect? in
                    if case .icon(let rect, .chevronRight, _) = command { return rect }
                    return nil
                }.first)
            #expect(label.x + label.width + 8 == chevron.x)
            #expect(frame.hits.first?.rect == Rect(0, 0, width, 36))
            #expect(!frame.hits.contains { $0.action == .activityGraph })
        }
    }
    @Test(arguments: [180.0, 280, 600])
    func rowFeedbackFitsBetweenTitleAndOutputControls(width: Double) throws {
        let model = activity([.running, .failed, .cancelled, .offline, .idle, .complete])
        var state = ActivityViewState()
        state.expandedGroups.insert(model.id)
        var list = DisplayList(width: width, height: 300)
        model.draw(
            in: Rect(0, 0, width, model.height(width: width, state: state)),
            viewport: Rect(0, 0, width, 300), state: state, into: &list)
        #expect(list.hits.filter { $0.action == .activityItem }.count == 6)
        #expect(list.hits.first?.accessibilityExpanded == true)
        for (i, item) in model.items.enumerated() {
            let hit = try #require(
                list.hits.first { $0.action == .activityItem && $0.value == item.node.id })
            #expect(hit.accessibilityExpanded == false)
            #expect(hit.accessibilityLabel?.contains(item.status.title) == true)
            let title = try #require(
                list.commands.compactMap { command -> Rect? in
                    if case .text(let rect, let text, _, _, _) = command, text == item.title,
                        rect.y == 44 + Double(i) * 34
                    {
                        return rect
                    }
                    return nil
                }.first)
            let marker = try #require(
                list.commands.compactMap { command -> Rect? in
                    switch command {
                    case .icon(let rect, let icon, _):
                        return rect.y == 46 + Double(i) * 34 && icon != .chevronRight ? rect : nil
                    case .rotatedIcon(let rect, .spinner, _, _):
                        return rect.y == 46 + Double(i) * 34 ? rect : nil
                    default: return nil
                    }
                }.first)
            #expect(title.x + title.width <= marker.x)
            #expect(marker.x + marker.width <= width - 56)
        }
        #expect(LoadingIndicatorPainter.apply(to: &list, at: 1))
        #expect(!LoadingIndicatorPainter.apply(to: &list, at: 1, reduceMotion: true))
        var offscreen = DisplayList(width: width, height: 100)
        model.draw(
            in: Rect(0, -500, width, 250), viewport: Rect(0, 0, width, 100), state: state,
            into: &offscreen)
        #expect(!LoadingIndicatorPainter.apply(to: &offscreen, at: 1))
    }
    @Test func emptyActivityDoesNotPretendWorkCompletedOrCreateDisclosure() {
        let model = activity([])
        var list = DisplayList(width: 400, height: 200)
        #expect(model.summary == "No activity" && model.id.isEmpty)
        #expect(model.height(width: 400, state: .init()) == 0)
        model.draw(
            in: Rect(0, 0, 400, 36), viewport: Rect(0, 0, 400, 200), state: .init(), into: &list)
        #expect(list.commands.isEmpty && list.hits.isEmpty)
    }
    @Test func disclosuresUseTheSameRecordsAndOnlyExpandSelectedOutput() async throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var firstCommand = ResourceNode(
            id: "first-command", parentID: root.id, title: "pwd", content: .process(command: "pwd"),
            status: .complete)
        firstCommand.output = "/work\n"
        var secondCommand = ResourceNode(
            id: "second-command", parentID: root.id, title: "ls", content: .process(command: "ls"),
            status: .running)
        secondCommand.output = String(repeating: "long output\n", count: 100)
        var first = ResourceNode(
            id: "first", parentID: root.id, title: "pwd", content: .message(role: .tool, body: ""),
            status: .complete)
        first.actionCall = ActionCall(
            id: "first-call", name: "command_run", arguments: ["command": .string("pwd")])
        first.actionResult = ActionResult(
            callID: "first-call", content: .object(["operationID": .string(firstCommand.id)]))
        var second = ResourceNode(
            id: "second", parentID: root.id, title: "ls", content: .message(role: .tool, body: ""),
            status: .complete)
        second.actionCall = ActionCall(
            id: "second-call", name: "command_run", arguments: ["command": .string("ls")])
        second.actionResult = ActionResult(
            callID: "second-call", content: .object(["operationID": .string(secondCommand.id)]))
        let
            snapshot = WorkspaceSnapshot(nodes: [root, first, firstCommand, second, secondCommand]),
            index = WorkspaceIndex(snapshot), preparer = NotebookPreparer()
        var state = ActivityViewState()
        let closed = await preparer.prepare(
            root: root, snapshot: snapshot, index: index, width: 600)
        #expect(closed.height(width: 600) == 36)
        state.expandedGroups.insert(first.id)
        let rows = await preparer.prepare(
            root: root, snapshot: snapshot, index: index, width: 600, activityState: state)
        #expect(rows.height(width: 600) == 104)
        state.expandedItems.insert(first.id)
        let opened = await preparer.prepare(
            root: root, snapshot: snapshot, index: index, width: 600, activityState: state)
        #expect(opened.height(width: 600) > rows.height(width: 600))
        #expect(opened.height(width: 600) < 300)
        var list = DisplayList(width: 600, height: 400)
        opened.draw(snapshot: snapshot, in: Rect(0, 0, 600, 400), scroll: 0, into: &list)
        #expect(list.textDocuments.first?.text.contains("/work") == true)
        #expect(list.textDocuments.first?.text.contains("long output") == false)
        #expect(list.hits.filter { $0.action == .activityItem }.count == 2)
        #expect(list.hits.contains { $0.action == .activityGraph })
        state.graphGroups.insert(first.id)
        let graph = await preparer.prepare(
            root: root, snapshot: snapshot, index: index, width: 600, activityState: state)
        #expect(graph.cells.map(\.node.id) == opened.cells.map(\.node.id))
        #expect(await preparer.preparationCount == 4)
    }
    @Test func typedCommandsStayVisibleOutsideCollapsedAIActivity() async throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var shell = ResourceNode(
            id: "shell", parentID: root.id, title: "Bash", content: .process(command: "Bash"),
            status: .running)
        shell.execution = ProcessExecution(targetID: nil, directory: "/work", isSession: true)
        var aiCommand = ResourceNode(
            id: "ai-command", parentID: shell.id, title: "pwd", content: .process(command: "pwd"),
            status: .complete)
        aiCommand.output = "AI-only output"
        var action = ResourceNode(
            id: "action", parentID: root.id, title: "Run command",
            content: .message(role: .tool, body: ""), status: .complete)
        action.actionCall = ActionCall(
            id: "call", name: "command_run", arguments: ["command": .string("pwd")])
        action.actionResult = ActionResult(
            callID: "call", content: .object(["operationID": .string(aiCommand.id)]))
        var typed = ResourceNode(
            id: "typed", parentID: shell.id, title: "ls", content: .process(command: "ls"),
            status: .running)
        typed.execution = ProcessExecution(targetID: nil, directory: "/work", sessionID: shell.id)
        typed.output = "Applications  Documents  Library"
        var again = ResourceNode(
            id: "again", parentID: shell.id, title: "ls", content: .process(command: "ls"),
            status: .complete)
        again.output = "Music  Public"
        var snapshot = WorkspaceSnapshot(nodes: [root, shell, action, aiCommand, typed, again])
        let preparer = NotebookPreparer()
        for status in [NodeStatus.running, .complete, .failed] {
            typed.status = status
            snapshot.nodes[4] = typed
            let notebook = await preparer.prepare(
                root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 600)
            var list = DisplayList(width: 600, height: 500)
            notebook.draw(snapshot: snapshot, in: Rect(0, 0, 600, 500), scroll: 0, into: &list)
            let text = try #require(list.textDocuments.first?.text)
            #expect(text.contains("$ ls\nApplications  Documents  Library"))
            #expect(text.contains("$ ls\nMusic  Public"))
            #expect(!text.contains("AI-only output"))
            #expect(list.hits.filter { $0.action == .activityGroup }.map(\.value) == [action.id])
            #expect(!list.hits.contains { $0.action == .activityItem })
        }
    }
    @Test func commandToolOutputIsMeasuredAsSourceAndNotDuplicated() {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var command = ResourceNode(
            id: "command", parentID: root.id, title: "cat log",
            content: .process(command: "cat log"), status: .complete)
        command.output = "first\nsecond"
        var action = ResourceNode(
            id: "action", parentID: root.id, title: "Run command",
            content: .message(role: .tool, body: ""), status: .complete)
        action.actionCall = ActionCall(
            id: "call", name: "command_run", arguments: ["command": .string("cat log")])
        action.actionResult = ActionResult(
            callID: "call", content: .object(["operationID": .string(command.id)]))
        let snapshot = WorkspaceSnapshot(nodes: [root, action, command]),
            presentation = ActionPresentation(node: action, snapshot: snapshot)
        #expect(presentation.text == command.output)
        #expect(
            ActionRenderer().height(presentation, width: 500) == 76 + 40
                + SourceTextLayout(command.output).height + 8)
        var state = ActivityViewState()
        state.expandedGroups.insert(action.id)
        state.expandedItems.insert(action.id)
        let notebook = Notebook(root: root, snapshot: snapshot, activityState: state)
        var list = DisplayList(width: 600, height: 400)
        notebook.draw(snapshot: snapshot, in: Rect(0, 0, 600, 400), scroll: 0, into: &list)
        #expect(list.hits.filter { $0.action == .activityItem }.count == 1)
        #expect(list.textDocuments.first?.text == command.output)
    }
}
