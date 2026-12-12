import Testing
import StingProtocol
import StingRender

struct TerminalTextTests {
    @Test func plainOutputPreservesBlankLinesAndIndentation() {
        let text = "first\n\n    indented\n\tcolumn\n"
        #expect(TerminalText.snapshot(text) == text)
        #expect(TerminalText.snapshot("first\r\n\r\n    indented\r\n") == "first\n\n    indented\n")
    }
    @Test func screenRedrawReplacesPreviousFrameAndHidesControlSequences() {
        let first = "\u{1b}[H\u{1b}[2JProcesses: 100\r\nCPU: 10%"
        let next = "\u{1b}[H\u{1b}[1mProcesses: 9\u{1b}[0m\u{1b}[K\r\nCPU: 2%\u{1b}[K"
        #expect(TerminalText.snapshot(first + next) == "Processes: 9\nCPU: 2%")
        #expect(TerminalText.snapshot(first + "\u{1b}[H\u{1b}[") == "Processes: 100\nCPU: 10%")
    }
    @Test func progressAndBackspaceOverwriteWithoutAddingLines() {
        #expect(TerminalText.snapshot("Downloading 100%\rDone\u{1b}[K\n") == "Done\n")
        #expect(TerminalText.snapshot("abc\u{8}d") == "abd")
        #expect(TerminalText.snapshot("\u{1b}]0;Window title\u{7}hello") == "hello")
    }
    @Test func commandCellsAreCompactAndPreserveIntentionalBlankLines() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var command = ResourceNode(
            id: "command", parentID: root.id, title: "printf",
            content: .process(command: "printf example"))
        command.output = "first\n\n    indented\n"
        let snapshot = WorkspaceSnapshot(nodes: [root, command])
        let notebook = Notebook(root: root, snapshot: snapshot)
        guard case .command(_, let layout) = try #require(notebook.cells.first) else {
            Issue.record("Missing command")
            return
        }
        #expect(layout.lines == ["$ printf example", "first", "", "    indented"])
        #expect(layout.text == "$ printf example\nfirst\n\n    indented\n")
        #expect(layout.height == 96)
        command.output = ""
        let quiet = Notebook(root: root, snapshot: .init(nodes: [root, command]))
        guard case .command(_, let quietLayout) = try #require(quiet.cells.first) else {
            Issue.record("Missing quiet command")
            return
        }
        #expect(quietLayout.lines == ["$ printf example"])
        #expect(quietLayout.height == 36)
    }
}
