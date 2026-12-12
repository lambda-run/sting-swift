import Foundation
import Testing
import StingProtocol
import StingRender

struct TranscriptNavigationTests {
    @Test func thinkingStreamsThenCollapsesAndCanReopen() async throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var reply = ResourceNode(id: "reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: ""), status: .running)
        var state = ActivityViewState()
        let preparer = NotebookPreparer()
        func frame() async -> DisplayList {
            let snapshot = WorkspaceSnapshot(nodes: [root, reply])
            let notebook = await preparer.prepare(root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot),
                                                  width: 600, activityState: state)
            var list = DisplayList(width: 600, height: 480)
            notebook.draw(snapshot: snapshot, in: Rect(0, 0, 600, 480), scroll: 0, into: &list)
            return list
        }
        reply.thinkingSummary = .init(text: "Checking", isStreaming: true)
        let initial = await frame()
        #expect(initial.hits.first { $0.action == .activityGroup }?.accessibility.expanded == true)
        reply.thinkingSummary?.text += " files"
        let streaming = await frame()
        #expect(streaming.textDocuments.first?.text.contains("Checking files") == true)
        reply.thinkingSummary?.isStreaming = false
        reply.content = .message(role: .assistant, body: "Found the file.")
        let finished = await frame()
        let disclosure = try #require(finished.hits.first { $0.action == .activityGroup })
        #expect(disclosure.accessibility.expanded == false)
        #expect(finished.textDocuments.first?.text.contains("Checking files") == false)
        state.toggleGroup(disclosure.value, isExpanded: false)
        let reopened = await frame()
        #expect(reopened.textDocuments.first?.text.contains("Checking files") == true)
        #expect(reopened.textDocuments.first?.text.contains("Found the file.") == true)
    }
    @Test func inlineFragmentsAndResponseHeaderDoNotAddOverlappingNumbers() async {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let message = ResourceNode(id: "reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: "Before **bold** $x^2$ after the formula."), status: .running)
        let snapshot = WorkspaceSnapshot(nodes: [root, message])
        let notebook = await NotebookPreparer().prepare(root: root, snapshot: snapshot,
            index: WorkspaceIndex(snapshot), width: 1000, lineNumbers: true)
        #expect(notebook.navigationLines.count == 2) // Status header and one visual text line.
        for (first, second) in zip(notebook.navigationLines, notebook.navigationLines.dropFirst()) {
            #expect(first.y + min(24, first.height) <= second.y)
        }
    }

    @Test(arguments: [280.0, 520, 1000])
    func tableNumbersFollowVisibleRowsWithoutDuplicatingColumns(width: Double) async throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let reason = String(repeating: "Keep this folder because it contains active project data. ", count: 4)
        let body = """
        ## Reviewed and left untouched

        | Folder/files | Reason | Size |
        | --- | --- | --- |
        | `.build` | \(reason) | **5.8 GB** |
        | `.models` | Local models | **793 MB** |
        | `dist` | Release app | **58 MB** |
        | New source files and docs | User work | — |

        This was a conservative cleanup.
        """
        let message = ResourceNode(id: "reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: body), status: .complete)
        let snapshot = WorkspaceSnapshot(nodes: [root, message])
        let notebook = await NotebookPreparer().prepare(root: root, snapshot: snapshot,
            index: WorkspaceIndex(snapshot), width: width, lineNumbers: true)
        for mode in [LineNumberMode.absolute, .relative] {
            var list = DisplayList(width: width, height: 6000)
            notebook.draw(snapshot: snapshot, in: Rect(0, 0, width, 6000), scroll: 0,
                owner: PaneControlTarget("pane", root.id), lineNumbers: mode, into: &list)
            let document = try #require(list.textDocuments.first)
            let visibleTextRows = Set(document.lines.map { $0.rect.y })
            let numbers = list.hits.filter { $0.action == .transcriptLine }.map(\.rect)
            #expect(numbers.count == visibleTextRows.count)
            #expect(Set(numbers.map(\.y)) == visibleTextRows)
            for (first, second) in zip(numbers, numbers.dropFirst()) {
                #expect(first.y + first.height <= second.y + 0.001)
            }
            let normalized = document.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            #expect(normalized.contains(reason.trimmingCharacters(in: .whitespaces)))
            #expect(document.text.contains(".models") && document.text.contains("793 MB"))
        }
    }

    @Test(arguments: [false, true])
    func activitySummaryHasOneNonoverlappingLineNumber(expanded: Bool) async throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let question = ResourceNode(id: "question", parentID: root.id, title: "Question",
            content: .message(role: .user, body: "Check the project"), status: .complete)
        let actions = (0..<6).map { i in
            var node = ResourceNode(id: "action-\(i)", parentID: root.id, title: "Read resource",
                content: .message(role: .tool, body: ""), status: .complete)
            node.actionCall = ActionCall(id: "call-\(i)", name: "resource_read", arguments: [:])
            node.actionResult = ActionResult(callID: "call-\(i)", content: .string("Done"))
            return node
        }
        let answer = ResourceNode(id: "answer", parentID: root.id, title: "Answer",
            content: .message(role: .assistant, body: "The project is checked."), status: .complete)
        let snapshot = WorkspaceSnapshot(nodes: [root, question] + actions + [answer])
        var activity = ActivityViewState()
        if expanded { activity.expandedGroups.insert(actions[0].id) }
        let notebook = await NotebookPreparer().prepare(root: root, snapshot: snapshot,
            index: WorkspaceIndex(snapshot), width: 600, activityState: activity, lineNumbers: true)
        #expect(notebook.navigationLines.count == 3)
        #expect(notebook.navigationLines.filter { $0.text == "6 actions completed" }.count == 1)
        for mode in [LineNumberMode.absolute, .relative] {
            var list = DisplayList(width: 600, height: 1000)
            notebook.draw(snapshot: snapshot, in: Rect(0, 0, 600, 1000), scroll: 0,
                owner: PaneControlTarget("pane", root.id), lineNumbers: mode, into: &list)
            let numbers = list.hits.filter { $0.action == .transcriptLine }.map(\.rect)
            #expect(numbers.count == 3)
            for (first, second) in zip(numbers, numbers.dropFirst()) {
                #expect(first.y + first.height <= second.y)
            }
            let group = try #require(list.hits.first { $0.action == .activityGroup })
            #expect(numbers.filter { $0.y >= group.rect.y && $0.y < group.rect.y + group.rect.height }.count == 1)
        }
    }

    @Test func relativeNumbersKeepTheCurrentLineAbsolute() {
        #expect(LineNumberMode.relative.label(row: 19, active: 19) == "20")
        #expect(LineNumberMode.relative.label(row: 9, active: 19) == "10")
        #expect(LineNumberMode.absolute.label(row: 9, active: 19) == "10")
        #expect(LineNumberMode.off.label(row: 9, active: 19).isEmpty)
    }

    @Test func countedMovesAndGotoClampToTheTranscript() {
        let lines = (0..<30).map { TranscriptLine(y: Double($0 * 20), height: 20, text: "hello") }
        var cursor = TranscriptCursor(rootID: "chat")
        cursor.move(rows: 10, columns: 3, in: lines)
        #expect(cursor.row == 10 && cursor.column == 3)
        cursor.go(to: 24, in: lines)
        #expect(cursor.row == 24 && cursor.column == 0)
        cursor.go(to: Int.max, in: lines)
        #expect(cursor.row == 29)
        cursor.move(rows: -100, columns: 100, in: lines)
        #expect(cursor.row == 0 && cursor.column == 5)
        cursor.move(in: [])
        #expect(cursor.row == 0 && cursor.column == 0)
    }

    @Test func numberedLayoutWrapsWithoutCopyingGutterNumbers() async throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let message = ResourceNode(
            id: "message", parentID: root.id, title: "Assistant",
            content: .message(
                role: .assistant, body: String(repeating: "A longer reply with words. ", count: 20))
        )
        let snapshot = WorkspaceSnapshot(nodes: [root, message]), preparer = NotebookPreparer()
        let plain = await preparer.prepare(
            root: root, snapshot: snapshot,
            index: WorkspaceIndex(snapshot), width: 400)
        let numbered = await preparer.prepare(
            root: root, snapshot: snapshot,
            index: WorkspaceIndex(snapshot), width: 400, lineNumbers: true)
        #expect(numbered.navigationLines.count > plain.navigationLines.count)
        #expect(numbered.navigationLines.map(\.y) == numbered.navigationLines.map(\.y).sorted())
        #expect(await preparer.preparationCount == 2)
        var absolute = DisplayList(width: 400, height: 1000), relative = absolute
        numbered.draw(
            snapshot: snapshot, in: Rect(0, 0, 400, 1000), scroll: 0,
            owner: PaneControlTarget("pane", "chat"), lineNumbers: .absolute,
            cursor: .init(rootID: "chat", row: 3), into: &absolute)
        numbered.draw(
            snapshot: snapshot, in: Rect(0, 0, 400, 1000), scroll: 0,
            owner: PaneControlTarget("pane", "chat"), lineNumbers: .relative,
            cursor: .init(rootID: "chat", row: 3), into: &relative)
        let document = try #require(absolute.textDocuments.first)
        #expect(document.text == relative.textDocuments.first?.text)
        #expect(document.text.hasPrefix("A longer reply"))
        #expect(absolute.hits.contains { $0.action == .transcriptLine })
        #expect(document.lines.allSatisfy { $0.rect.x >= Notebook.lineNumberGutter })
    }

    @Test func lineNumberPreferenceSurvivesSettingsRoundTrip() throws {
        let defaults = try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8))
        #expect(defaults.transcriptLineNumbers == .absolute)
        var settings = defaults
        settings.transcriptLineNumbers = .relative
        let restored = try JSONDecoder().decode(
            UserSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.transcriptLineNumbers == .relative)
    }
}
