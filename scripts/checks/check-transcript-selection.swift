import AppKit
import StingProtocol
import StingRender

/// Native font hit testing against the same transcript documents used by Metal.
@main enum TranscriptSelectionCheck {
    @MainActor static func main() async {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var user = ResourceNode(
            id: "question", parentID: root.id, title: "Question",
            content: .message(role: .user, body: "Hello café 🐝"))
        var command = ResourceNode(
            id: "command", parentID: root.id, title: "Command",
            content: .process(command: "printf hello"))
        var reply = ResourceNode(
            id: "answer", parentID: root.id, title: "Answer",
            content: .message(
                role: .assistant, body: String(repeating: "**A later** line\n", count: 30)),
            status: .complete)
        user.createdAt = Date(timeIntervalSince1970: 1)
        command.createdAt = Date(timeIntervalSince1970: 2)
        command.output = "\tworld\n"
        reply.createdAt = Date(timeIntervalSince1970: 3)
        let snapshot = WorkspaceSnapshot(nodes: [root, user, command, reply])
        let notebook = await NotebookPreparer().prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 640)
        let viewport = Rect(0, 0, 640, 240)
        func frame(scroll: Double) -> DisplayList {
            var display = DisplayList(width: 640, height: 240)
            notebook.draw(snapshot: snapshot, in: viewport, scroll: scroll, into: &display)
            for index in display.textDocuments.indices {
                display.textDocuments[index].id = "chat:" + display.textDocuments[index].id
            }
            return display
        }
        var first = frame(scroll: 0)
        precondition(first.textDocuments.count == 1, "A chat is one selectable transcript")
        let document = first.textDocuments[0]
        let expected =
            "› Hello café 🐝\n\n$ printf hello\n\tworld\n\n"
            + String(repeating: "A later line\n", count: 30) + "\n"
        precondition(
            document.text == expected, "Copy must include every message and preserve shell tabs")
        for row in document.lines {
            let range = NSRange(
                location: row.start,
                length: row.documentOffset(at: row.text.utf16.count) - row.start)
            precondition(range.location + range.length <= document.text.utf16.count)
            let actual = (document.text as NSString).substring(with: range)
            precondition(
                actual == row.text
                    || actual.replacingOccurrences(of: "\t", with: "    ") == row.text,
                "Selectable line offsets must refer to their rendered text")
        }
        let selection = RenderedTextSelection()
        let start = document.lines.first { $0.text == "› Hello café 🐝" }!
        let end = document.lines.first { $0.text == "$ printf hello" }!
        precondition(
            selection.begin(
                at: CGPoint(x: start.rect.x, y: start.rect.y + 4), in: first, clicks: 1,
                extend: false))
        selection.drag(to: CGPoint(x: end.rect.x + end.rect.width, y: end.rect.y + 4), in: first)
        precondition(
            selection.selection?.selectedText == "› Hello café 🐝\n\n$ printf hello",
            "Dragging must cross message and command cells")
        selection.end()
        selection.selectAll(in: first, documentPrefix: "chat:")
        precondition(selection.selection?.selectedText == expected)
        var scrolled = frame(scroll: 500)
        selection.decorate(&scrolled)
        precondition(
            selection.selection?.selectedText == expected, "Scrolling must not discard selection")
        precondition(
            scrolled.commands.contains {
                if case .fill(_, let ink) = $0 { return ink.a == 0.28 }
                return false
            }, "Selected offscreen messages should highlight when scrolled into view")
        var other = SelectableDocument(text: "Other pane", viewport: viewport, lines: [])
        other.id = "other:transcript"
        first.textDocuments.append(other)
        selection.clear()
        selection.selectAll(in: first, documentPrefix: "chat:")
        precondition(
            selection.selection?.selectedText == expected, "Select All must target the active pane")
        print(
            "Native transcript selection passed: cross-cell drag, Unicode offsets, full transcript copy, scroll persistence, active-pane isolation"
        )
    }
}
