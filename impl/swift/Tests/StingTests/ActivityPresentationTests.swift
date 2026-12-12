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
            ([.idle], "1 action · planned", .question, .muted),
            ([.running], "Running 1 action", .spinner, .accent),
            ([.complete], "1 action completed", .check, .success),
            ([.failed], "1 action failed", .close, .danger),
            ([.cancelled], "1 action · stopped", .stop, .muted),
            ([.offline], "1 action · offline", .warning, .warning),
            ([.failed, .cancelled], "2 actions · 1 failed", .close, .danger),
            ([.idle, .complete], "2 actions · planned", .question, .muted),
            ([.offline, .complete], "2 actions · offline", .warning, .warning),
            ([.running, .failed, .running], "Running · 0/3 done", .spinner, .accent),
            ([.complete, .complete], "2 actions completed", .check, .success),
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
                        return r.x == 12 ? (symbol, tone) : nil
                    default: return nil
                    }
                }.first)
            #expect(marker.0 == icon && marker.1 == ink)
            #expect(list.hits.first?.accessibility.label == "Expand activity: " + summary)
            #expect(list.hits.first?.accessibility.expanded == false)
            #expect(list.hits.first?.rect.width == 500)
            #expect(LoadingIndicatorPainter.apply(to: &list, at: 1) == statuses.contains(.running))
        }
        let denied = activity([.complete, .cancelled], declined: true)
        var frame = DisplayList(width: 500, height: 200)
        denied.draw(
            in: Rect(0, 0, 500, 36), viewport: Rect(0, 0, 500, 200), state: .init(), into: &frame)
        #expect(denied.summary == "2 actions · 1 declined")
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
            #expect(label.width == width - 62)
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
        let rowsY = model.height(width: width, state: .init())
        var state = ActivityViewState()
        state.expandedGroups.insert(model.id)
        var list = DisplayList(width: width, height: 400)
        model.draw(
            in: Rect(0, 0, width, model.height(width: width, state: state)),
            viewport: Rect(0, 0, width, 400), state: state, into: &list)
        #expect(list.hits.filter { $0.action == .activityItem }.count == 6)
        #expect(list.hits.first?.accessibility.expanded == true)
        let styles: [(IconName, Ink)] = [
            (.spinner, .accent), (.close, .danger), (.stop, .muted),
            (.warning, .warning), (.question, .muted), (.check, .success),
        ]
        for (i, item) in model.items.enumerated() {
            let hit = try #require(
                list.hits.first { $0.action == .activityItem && $0.value == item.node.id })
            #expect(hit.accessibility.expanded == false)
            #expect(hit.accessibility.label?.contains(i == 4 ? "Planned" : item.status.title) == true)
            let title = try #require(
                list.commands.compactMap { command -> Rect? in
                    if case .text(let rect, let text, _, _, _) = command, text == item.title,
                        rect.y == rowsY + 8 + Double(i) * 34
                    {
                        return rect
                    }
                    return nil
                }.first)
            let marker = try #require(
                list.commands.compactMap { command -> (Rect, IconName, Ink)? in
                    switch command {
                    case .icon(let rect, let icon, let ink), .rotatedIcon(let rect, let icon, let ink, _):
                        return rect.y == rowsY + 8 + Double(i) * 34 && rect.x < title.x
                            ? (rect, icon, ink) : nil
                    default: return nil
                    }
                }.first)
            #expect(marker.0.x + marker.0.width <= title.x)
            #expect(marker.1 == styles[i].0 && marker.2 == styles[i].1)
            #expect(title.x + title.width <= width - 56)
            if i < model.items.count - 1 {
                #expect(list.commands.contains { command in
                    guard case .line(let x1, let y1, let x2, let y2, 1.5, _) = command else { return false }
                    return x1 == marker.0.x + 8 && x2 == x1 && y1 == marker.0.y + 18
                        && y2 == marker.0.y + 32
                })
            }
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

    @Test(arguments: [false, true])
    func collapsedActivityShowsTheFailedCommandAndItsDiagnostic(hasExitCode: Bool) throws {
        let finished = ResourceNode(
            id: "finished", title: "Read resource", content: .process(command: "pwd"), status: .complete)
        var command = ResourceNode(
            id: "command", title: "Run tool", content: .process(command: "./tool --help"), status: .failed)
        command.execution = ProcessExecution(
            targetID: nil, directory: "/work", exitCode: hasExitCode ? 126 : nil)
        let diagnostic = "(eval):1: exec format error: ./tool"
        command.output = String(repeating: "ordinary output\n", count: 800) + diagnostic
            + "\nMore ordinary output\n"
        var action = ResourceNode(
            id: "action", title: "Run tool", content: .message(role: .tool, body: ""), status: .complete)
        action.actionCall = ActionCall(
            id: "call", name: "command_run", arguments: ["command": .string("./tool --help")])
        action.actionResult = ActionResult(
            callID: "call", content: .object(["operationID": .string(command.id)]))
        let snapshot = WorkspaceSnapshot(nodes: [finished, action, command])
        let model = ActivityPresentation(nodes: [finished, action], snapshot: snapshot)
        let rect = Rect(0, 0, 400, model.height(width: 400, state: .init()))
        var list = DisplayList(width: 400, height: rect.height)
        let owner = PaneControlTarget("pane", "chat")
        model.draw(in: rect, viewport: rect, state: .init(), owner: owner, into: &list)
        let link = try #require(list.hits.first { $0.action == .activityFailure })
        #expect(link.value == action.id)
        #expect(link.accessibility.parentID == model.id && link.accessibility.expanded == false)
        #expect(list.messageContextRegions?.last { $0.rect.contains(link.rect) }?.target
            == PaneControlTarget(owner.paneID, action.id).encoded)
        #expect(link.accessibility.label?.contains(hasExitCode ? "Action 2 of 2 · Exit 126"
            : "Action 2 of 2 · Failed") == true)
        #expect(link.accessibility.help == diagnostic)
        let document = try #require(list.textDocuments.first)
        #expect(document.lines.map(\.text) == [diagnostic, "./tool --help",
            hasExitCode ? "Action 2 of 2 · Exit 126" : "Action 2 of 2 · Failed"])
        for row in document.lines {
            var selection = TextSelection(document: document, offset: row.start)
            selection.focus = row.start + row.text.utf16.count
            #expect(selection.selectedText == row.text)
        }
        #expect(ChatPin.outputResource(action, in: snapshot).id == command.id)
        #expect(list.hits.allSatisfy { $0.action != .activityItem })
        var opened = ActivityViewState()
        opened.toggleGroup(model.id, isExpanded: false)
        opened.expandedItems.insert(action.id)
        let expandedRect = Rect(0, 0, 400, model.height(width: 400, state: opened))
        var expandedList = DisplayList(width: 400, height: expandedRect.height)
        model.draw(in: expandedRect, viewport: expandedRect, state: opened, owner: owner, into: &expandedList)
        #expect(expandedList.hits.first { $0.action == .activityFailure }?.accessibility.expanded == true)
        #expect(expandedList.textDocuments.first?.text.contains("More ordinary output") == true)
        #expect(list.commands.contains {
            if case .text(_, let text, _, _, _) = $0 { return text == diagnostic }
            return false
        })
    }

    @Test func archivedShellFailureLeadsWithExceptionAndKeepsFullOutput() throws {
        var action = ResourceNode(id: "read-csv", title: "Run command",
            content: .message(role: .tool, body: ""), status: .complete)
        action.actionCall = ActionCall(id: "call", name: "shell_run",
            arguments: ["command": .string("python3 - <<'PY'\nimport csv\nPY")])
        let output = "Wrote 55 rows\nTraceback (most recent call last):\nKeyError: 'name'"
        action.actionResult = ActionResult(callID: "call", content: .object([
            "operationID": .string("removed"), "output": .string(output), "exitCode": .number(1)]))
        let snapshot = WorkspaceSnapshot(nodes: [action])
        let activity = ActivityPresentation(nodes: [action], snapshot: snapshot)
        #expect(activity.summary == "1 action failed")
        #expect(activity.items.first?.text.contains("Wrote 55 rows") == true)
        #expect(activity.selectableText(width: 400, state: .init()).components(separatedBy: "\n")
            == ["KeyError: 'name'", "python3 - <<'PY'", "Action 1 of 1 · Exit 1"])

        action.actionResult = ActionResult(callID: "call", content: .string("Cancelled"), isError: true, failure: .cancelled)
        #expect(ActivityPresentation(nodes: [action], snapshot: snapshot).summary == "1 action · stopped")
    }

    @Test func liveReplyFoldsThinkingIntoItsLatestActionGroup() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var reply = ResourceNode(
            id: "reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: ""), status: .running)
        var action = ResourceNode(
            id: "action", parentID: reply.id, title: "Read resource",
            content: .message(role: .tool, body: ""), status: .running)
        action.actionCall = ActionCall(id: "call", name: "resource_read", arguments: [:])
        action.createdAt = reply.createdAt.addingTimeInterval(1)

        func frame(state: ActivityViewState = .init()) -> DisplayList {
            let snapshot = WorkspaceSnapshot(nodes: [root, reply, action])
            var list = DisplayList(width: 600, height: 400)
            Notebook(root: root, snapshot: snapshot, activityState: state).draw(
                snapshot: snapshot, in: Rect(0, 0, 600, 400), scroll: 0,
                owner: PaneControlTarget("pane", root.id), into: &list)
            return list
        }
        let running = frame()
        #expect(!running.hits.contains { $0.accessibility.label == "Assistant · Thinking" })
        let group = try #require(running.hits.first { $0.action == .activityGroup })
        #expect(group.accessibility.expanded == true)
        #expect(running.hits.contains { $0.action == .activityItem && $0.value == action.id })
        #expect(running.messageContextRegions?.contains {
            PaneControlTarget.decode($0.target)?.itemID == reply.id
        } == true)
        var state = ActivityViewState()
        state.toggleGroup(group.value, isExpanded: true)
        #expect(!frame(state: state).hits.contains { $0.action == .activityItem })

        action.status = .complete
        action.operationDuration = 2.5
        action.actionResult = ActionResult(callID: "call", content: .string("Output"))
        let thinking = frame()
        #expect(thinking.hits.contains {
            $0.action == .activityGroup && $0.accessibility.label?.contains("Thinking… · 1 action completed") == true
        })
        #expect(thinking.commands.contains {
            if case .rightText(_, let label, _, _, _) = $0 { return label.hasSuffix("5s") }
            return false
        })
        reply.status = .complete
        reply.content = .message(role: .assistant, body: "Here is the result.")
        let finished = frame()
        #expect(finished.hits.first { $0.action == .activityGroup }?.accessibility.expanded == false)
        #expect(finished.textDocuments.first?.text.contains("Here is the result.") == true)
    }
    @Test func liveAcceptedCallsAppearAsPlannedUntilTheyStart() async throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var reply = ResourceNode(id: "reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: ""), status: .running)
        var first = ResourceNode(id: "first", parentID: reply.id, title: "Read",
            content: .message(role: .tool, body: ""), status: .running)
        let reading = ActionCall(id: "read", name: "resource_read", arguments: [:])
        let listing = ActionCall(id: "list", name: "resource_list", arguments: [:])
        first.actionCall = reading
        let preparer = NotebookPreparer()
        func draw(_ snapshot: WorkspaceSnapshot) async -> DisplayList {
            let viewport = Rect(0, 0, 600, 400)
            let notebook = await preparer.prepare(
                root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: viewport.width)
            var list = DisplayList(width: viewport.width, height: viewport.height)
            notebook.draw(snapshot: snapshot, in: viewport, scroll: 0, into: &list)
            return list
        }

        reply.modelTurns = [.init(role: .assistant, toolCalls: [reading])]
        let initial = await draw(.init(nodes: [root, reply, first]))
        #expect(initial.hits.filter { $0.action == .activityItem }.count == 1)

        reply.modelTurns = [.init(role: .assistant, toolCalls: [reading, listing])]
        let waiting = await draw(.init(nodes: [root, reply]))
        #expect(waiting.hits.filter { $0.accessibility.label?.contains(" · Planned") == true }.count == 2)
        let planned = await draw(.init(nodes: [root, reply, first]))
        let row = try #require(planned.hits.first { $0.accessibility.label?.contains(" · Planned") == true })
        #expect(!row.acceptsInput && row.accessibility.role == .staticText)
        #expect(planned.commands.contains {
            if case .icon(_, .question, .muted) = $0 { return true }
            return false
        })

        var second = ResourceNode(id: "second", parentID: reply.id, title: "List",
            content: .message(role: .tool, body: ""), status: .running)
        second.actionCall = listing
        first.status = .complete
        let started = await draw(.init(nodes: [root, reply, first, second]))
        #expect(started.hits.filter { $0.action == .activityItem }.map(\.value) == [first.id, second.id])
        #expect(started.hits.allSatisfy { $0.accessibility.label?.contains(" · Planned") != true })
    }

    @Test func transcriptPlacesEachRoundAroundItsActions() async throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let call = ActionCall(id: "read", name: "resource_read", arguments: [:])
        let result = ActionResult(callID: call.id, content: .string("Output"))
        let preamble = "I’ll read the file."
        let answer = "The file is ready."
        var reply = ResourceNode(id: "reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: preamble), status: .running)
        var action = ResourceNode(id: "action", parentID: reply.id, title: "Read",
            content: .message(role: .tool, body: ""), status: .running)
        action.actionCall = call
        reply.modelTurns = [.init(role: .assistant, content: preamble, toolCalls: [call])]
        reply.modelRoundThinking = [0: .init(text: "Find the file")]

        let viewport = Rect(0, 0, 680, 800)
        let preparer = NotebookPreparer()
        func frame(_ snapshot: WorkspaceSnapshot) async -> DisplayList {
            let notebook = await preparer.prepare(root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot),
                                                  width: viewport.width)
            var list = DisplayList(width: viewport.width, height: viewport.height)
            notebook.draw(snapshot: snapshot, in: viewport, scroll: 0, into: &list)
            return list
        }
        func row(_ text: String, _ list: DisplayList) throws -> Double {
            try #require(list.textDocuments.first?.lines.first { $0.text == text }).rect.y
        }

        let working = await frame(.init(nodes: [root, reply, action]))
        let runningGroup = try #require(working.hits.first {
            $0.action == .activityGroup && $0.value == action.id
        })
        #expect(try row("Thinking summary", working) < row(preamble, working))
        #expect(try row(preamble, working) < runningGroup.rect.y)
        #expect(!working.hits.contains { $0.accessibility.label == "Assistant · Writing" })

        action.status = .complete
        action.actionResult = result
        reply.modelTurns?.append(.init(role: .tool, toolResults: [result]))
        reply.modelRoundThinking?[2] = .init(text: "Interpret the result", isStreaming: true)
        let reasoning = await frame(.init(nodes: [root, reply, action]))
        let completedGroup = try #require(reasoning.hits.first {
            $0.action == .activityGroup && $0.value == action.id
        })
        #expect(completedGroup.rect.y < (try row("Assistant · Thinking", reasoning)))
        #expect(try row("Assistant · Thinking", reasoning) < row("Interpret the result", reasoning))
        #expect(!reasoning.hits.contains { $0.accessibility.label == "Assistant · Writing" })

        reply.modelRoundThinking?[2]?.isStreaming = false
        reply.content = .message(role: .assistant, body: preamble + answer)
        let writing = await frame(.init(nodes: [root, reply, action]))
        #expect(try row("Assistant · Writing", writing) < row(answer, writing))
        #expect(completedGroup.rect.y < (try row("Assistant · Writing", writing)))

        reply.modelTurns?.append(.init(role: .assistant, content: answer))
        reply.status = .complete
        // Legacy recordings have round text and tool IDs, but one aggregate summary.
        reply.thinkingSummary = .init(text: "Find the file\n\nInterpret the result")
        reply.modelRoundThinking = nil
        let saved = try WireCodec.decoder().decode(WorkspaceSnapshot.self,
            from: WireCodec.encoder().encode(WorkspaceSnapshot(nodes: [root, reply, action])))
        let restored = await frame(saved)
        let archivedGroup = try #require(restored.hits.first { $0.value == action.id })
        #expect(try row(preamble, restored) < archivedGroup.rect.y)
        #expect(archivedGroup.rect.y < (try row(answer, restored)))
        #expect(!restored.hits.contains { $0.accessibility.label == "Assistant · Writing" })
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
        #expect(closed.height(width: 600) == 52)
        state.expandedGroups.insert(first.id)
        let rows = await preparer.prepare(
            root: root, snapshot: snapshot, index: index, width: 600, activityState: state)
        #expect(rows.height(width: 600) - closed.height(width: 600) == 68)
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
