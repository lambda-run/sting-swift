import Foundation
import Testing
import StingProtocol
import StingRender
import OneShotUICatalogSupport

struct ResponseStatusTests {
    @Test func thinkingRowHasVerticalBreathingRoom() throws {
        let node = ResourceNode(
            title: "Assistant", content: .message(role: .assistant, body: ""), status: .running)
        let status = ResponseStatus(node)
        let row = Rect(0, 0, 400, UIResponseStatus.height)
        let label = UIResponseStatus.labelRect(status, in: row)
        #expect(status.label == "Assistant · Thinking")
        #expect(label.y >= 12 && row.height - label.y - label.height >= 12)
        var list = DisplayList(width: 400, height: 100)
        UIResponseStatus.draw(status, in: row, viewport: row, into: &list)
        let icon = try #require(
            list.commands.compactMap { command -> Rect? in
                if case .rotatedIcon(let rect, .spinner, _, _) = command { return rect }
                return nil
            }.first)
        #expect(abs(icon.y + icon.height / 2 - label.y - label.height / 2) < 1)
    }
    @Test func responsePhasesDistinguishProgressAndIncompleteWork() {
        let phases: [ResponseStatus.Phase] = [
            .thinking, .writing, .failed, .stopped, .empty, .complete, .waiting,
        ]
        for (index, phase) in phases.enumerated() {
            let example = UILibrary.responseExample(index)
            #expect(ResponseStatus(example.snapshot.node("response.reply")!).phase == phase)
        }
        var failed = ResourceNode(
            title: "Assistant", content: .message(role: .assistant, body: ""), status: .failed)
        failed.output = " \n"
        #expect(ResponseStatus(failed).phase == .failed)
        let root = ResourceNode(id: "root", title: "Conversation", content: .conversation)
        failed.parentID = root.id
        let snapshot = WorkspaceSnapshot(nodes: [root, failed])
        var frame = DisplayList(width: 300, height: 600)
        Notebook(root: root, snapshot: snapshot).draw(
            snapshot: snapshot, in: Rect(0, 0, 300, 600), scroll: 0, into: &frame)
        #expect(
            frame.textDocuments.first?.text.split(whereSeparator: \.isWhitespace).joined(
                separator: " "
            ).contains("couldn’t be completed") == true)
        #expect(frame.textDocuments.first?.text.contains("No reply was returned") == false)
    }

    @Test func failedAndStoppedToolOnlyTurnsRemainVisible() {
        let root = ResourceNode(id: "root", title: "Conversation", content: .conversation)
        var node = ResourceNode(
            id: "reply", parentID: root.id, title: "Assistant",
            content: .message(role: .assistant, body: ""), status: .failed)
        node.modelTurns = [
            ModelTurn(
                role: .assistant,
                toolCalls: [ActionCall(id: "call", name: "resource.read", arguments: [:])])
        ]
        for status in [NodeStatus.failed, .cancelled, .running, .complete] {
            node.status = status
            let snapshot = WorkspaceSnapshot(nodes: [root, node])
            var frame = DisplayList(width: 400, height: 500)
            Notebook(root: root, snapshot: snapshot).draw(
                snapshot: snapshot, in: Rect(0, 0, 400, 500), scroll: 0, into: &frame)
            if status == .running {
                #expect(frame.hits.contains {
                    $0.action == .activityGroup && $0.accessibility.label?.contains("Thinking") == true
                })
            } else {
                #expect(frame.hits.contains { $0.accessibility.label == ResponseStatus(node).label }
                    == (status != .complete))
            }
        }
    }

    @Test(arguments: [160.0, 300, 900])
    func cachedAndImmediateStatusSelectionAgree(width: Double) async throws {
        for index in 0..<7 {
            let sample = UILibrary.responseExample(index), snapshot = sample.snapshot
            let raw = Notebook(root: sample.root, snapshot: snapshot)
            let prepared = await NotebookPreparer().prepare(
                root: sample.root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: width
            )
            var a = DisplayList(width: width, height: 900), b = a
            raw.draw(snapshot: snapshot, in: Rect(0, 0, width, 900), scroll: 0, into: &a)
            prepared.draw(snapshot: snapshot, in: Rect(0, 0, width, 900), scroll: 0, into: &b)
            #expect(raw.height(width: width) == prepared.height(width: width))
            #expect(a.textDocuments.first?.text == b.textDocuments.first?.text)
            #expect(
                a.textDocuments.first?.lines.map(\.rect) == b.textDocuments.first?.lines.map(\.rect)
            )
            let document = try #require(a.textDocuments.first)
            for line in document.lines {
                let text = document.text as NSString
                #expect(line.start >= 0 && line.start + line.text.utf16.count <= text.length)
                #expect(
                    text.substring(
                        with: NSRange(location: line.start, length: line.text.utf16.count))
                        == line.text)
            }
        }
    }

    @Test func motionRequiresVisibleRunningStatusAndHonorsReduceMotion() {
        let example = UILibrary.responseExample(1)
        func frame(_ rect: Rect = Rect(0, 0, 400, 400)) -> DisplayList {
            var list = DisplayList(width: 400, height: 400)
            Notebook(root: example.root, snapshot: example.snapshot).draw(
                snapshot: example.snapshot, in: rect, scroll: 0, into: &list)
            return list
        }
        func angle(_ list: DisplayList) -> Double? {
            list.commands.compactMap {
                if case .rotatedIcon(_, .spinner, _, let value) = $0 { return value }
                return nil
            }.first
        }
        var first = frame(), later = frame(), reduced = frame(),
            hidden = frame(Rect(0, -100, 400, 50))
        #expect(ResponseStatusPainter.apply(to: &first, at: 0))
        #expect(ResponseStatusPainter.apply(to: &later, at: 0.25))
        #expect(angle(first) != angle(later))
        #expect(
            !ResponseStatusPainter.apply(to: &reduced, at: 0.25, reduceMotion: true)
                && angle(reduced) == 0)
        #expect(!ResponseStatusPainter.apply(to: &hidden, at: 0.25))
        var clipped = DisplayList(width: 200, height: 100)
        UIResponseStatus.draw(
            ResponseStatus(example.snapshot.nodes[1]), in: Rect(0, -18, 200, 22),
            viewport: Rect(0, 0, 200, 100), into: &clipped)
        #expect(!ResponseStatusPainter.apply(to: &clipped, at: 0.25))
        #expect(!clipped.commands.contains { if case .rotatedIcon = $0 { true } else { false } })
        for index in 2..<7 {
            let sample = UILibrary.responseExample(index)
            var list = DisplayList(width: 400, height: 400)
            Notebook(root: sample.root, snapshot: sample.snapshot).draw(
                snapshot: sample.snapshot, in: Rect(0, 0, 400, 400), scroll: 0, into: &list)
            #expect(!ResponseStatusPainter.apply(to: &list, at: 0.25))
        }
    }

    @Test func streamingSelectionRetainsUnchangedTextAndRejectsReplacementsOrOtherResources() {
        func document(_ text: String, id: String = "transcript:chat", streaming: Bool = true)
            -> SelectableDocument
        {
            var result = SelectableDocument(text: text, viewport: Rect(0, 0, 500, 500), lines: [])
            result.id = id
            result.preservesSelectionOnUpdate = streaming
            return result
        }
        let body = "Keep 👩🏽‍💻 café é intact.", initial = "Assistant · Writing\n" + body
        var selection = TextSelection(
            document: document(initial), offset: (initial as NSString).range(of: body).location)
        selection.focus = initial.utf16.count
        let appended = selection.reconcile(with: document(initial + "\nNext part"))
        #expect(appended)
        #expect(selection.selectedText == body)
        let completed = selection.reconcile(with: document("Assistant\n" + body + "\nNext part"))
        #expect(completed)
        #expect(
            selection.selectedText == body && selection.range.location == "Assistant\n".utf16.count)
        let replaced = selection.reconcile(
            with: document("Assistant\nDifferent response\nNext part"))
        #expect(!replaced)
        let switched = selection.reconcile(with: document(selection.text, id: "transcript:other"))
        #expect(!switched)
        let untracked = selection.reconcile(with: document(selection.text + "!", streaming: false))
        #expect(!untracked)
        let anchor = selection.anchor
        selection.anchor = selection.focus
        selection.focus = anchor
        let reverse = selection.reconcile(with: document("Changed header\n" + body + "\nNext part"))
        #expect(reverse)
        #expect(selection.selectedText == body && selection.anchor > selection.focus)
    }
    @Test func recoveryTargetsBelongToTheFailedResponseAndStayInsideTheViewport() {
        for index in 0..<7 {
            let sample = UILibrary.responseExample(index)
            for width in [160.0, 400] {
                var list = DisplayList(width: width, height: 600)
                Notebook(root: sample.root, snapshot: sample.snapshot).draw(
                    snapshot: sample.snapshot, in: Rect(0, 0, width, 600), scroll: 0,
                    owner: PaneControlTarget("pane", sample.root.id), into: &list)
                let actions = list.hits.filter { $0.action == .responseCompose }
                #expect(actions.isEmpty == ![2, 3, 4].contains(index))
                for action in actions {
                    #expect(
                        PaneControlTarget.decode(action.value)
                            == PaneControlTarget("pane", "response.reply"))
                    #expect(
                        Rect(0, 0, width, 600).contains(action.rect) && action.rect.width >= 90
                            && action.rect.height >= 24)
                }
            }
        }
        var clipped = DisplayList(width: 200, height: 200)
        UIResponseStatus.recovery(
            in: Rect(0, -30, 200, 44), viewport: Rect(0, 0, 200, 200),
            target: PaneControlTarget("pane", "reply"), into: &clipped)
        #expect(!clipped.hits.contains { $0.action == .responseCompose })
    }
}
