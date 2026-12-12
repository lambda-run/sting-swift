import Foundation
import Testing
import StingProtocol
import StingRender

struct SourceTextTests {
    @Test func sourceIsOneContinuousSurfaceWithLineNumbersAndLiteralFences() {
        let source = "# Build stage\r\nFROM golang:1.24 AS builder\r\n\r\n```\r\n\tRUN echo 'hello'"
        let node = ResourceNode(
            title: "Dockerfile", content: .textFile(path: "/tmp/Dockerfile", body: source))
        var list = DisplayList(width: 900, height: 500)
        RendererRegistry().draw(
            node, snapshot: .init(nodes: [node]), in: Rect(0, 0, 900, 500), scroll: 0, into: &list)
        let numbers = list.commands.compactMap { command -> String? in
            if case .rightText(_, let text, _, _, _) = command { return text }
            return nil
        }
        let rows = list.commands.compactMap { command -> String? in
            if case .styledText(_, let runs, _, _) = command { return runs.map(\.text).joined() }
            return nil
        }
        #expect(numbers == ["1", "2", "3", "4", "5"])
        #expect(
            rows == [
                "# Build stage", "FROM golang:1.24 AS builder", "", "```", "    RUN echo 'hello'",
            ])
        #expect(
            !list.commands.contains {
                if case .fill = $0 { return true }
                return false
            })
    }

    @Test func syntaxPreservesTextAndDistinguishesCommentsStringsAndNumbers() {
        var lexer = SourceHighlighter(path: "/tmp/example.swift")
        let source = "let count = 42 // explain this"
        let runs = lexer.highlight(source)
        #expect(runs.map(\.text).joined() == source)
        #expect(runs.contains { $0.text == "let" && $0.ink == .source(.keyword) })
        #expect(runs.contains { $0.text == "42" && $0.ink == .source(.number) })
        #expect(runs.contains { $0.text == "// explain this" && $0.ink == .source(.comment) })
        let quoted = lexer.highlight("let text = \"// this is not a comment\"")
        #expect(quoted.contains { $0.text.contains("//") && $0.ink == .source(.string) })
        _ = lexer.highlight("/* opening")
        let continuation = lexer.highlight("still comment */ let value = 5")
        #expect(continuation.first?.ink == .source(.comment))
        #expect(continuation.contains { $0.text == "let" && $0.ink == .source(.keyword) })
    }

    @Test func sourceScrollIsBoundedAndOnlyVisibleLinesProduceDraws() {
        var list = DisplayList(width: 300, height: 100)
        let text = (1...1000).map { "let line\($0) = \($0)" }.joined(separator: "\n")
        SourceTextRenderer().draw(
            text: text, path: "test.swift", in: Rect(0, 0, 300, 100), scroll: 1_000_000, into: &list
        )
        let numbers = list.commands.compactMap {
            if case .rightText(_, let value, _, _, _) = $0 { return value }
            return nil as String?
        }
        #expect(numbers.last == "1000")
        #expect(numbers.count <= 6)
        #expect(SourceTextRenderer.expandTabs("a\tb\t") == "a   b   ")
    }

    @Test func trailingPaddingInTinyViewportsHasNoTextRows() {
        for path: String? in [nil, "test.swift"] {
            for height in [1.0, 4.0, 12.0] {
                var list = DisplayList(width: 300, height: height)
                SourceTextRenderer().draw(
                    layout: SourceTextLayout("one line"), path: path,
                    in: Rect(0, 0, 300, height), scroll: 1_000_000, into: &list)
                #expect(list.textDocuments.count == 1)
                #expect(list.textDocuments[0].lines.isEmpty)
            }
        }
    }

    @Test func notebookStopsAtTheFinalCommandInsteadOfScrollingIntoEmptySpace() {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var command = ResourceNode(
            id: "command", parentID: root.id,
            title: "pwd", content: .process(command: "pwd"))
        command.output = "/tmp"
        let snapshot = WorkspaceSnapshot(nodes: [root, command])
        var state = ActivityViewState()
        state.expandedGroups.insert(command.id)
        state.expandedItems.insert(command.id)
        let notebook = Notebook(root: root, snapshot: snapshot, activityState: state)
        var list = DisplayList(width: 300, height: 80)
        notebook.draw(snapshot: snapshot, in: Rect(0, 0, 300, 80), scroll: 1_000_000, into: &list)
        #expect(list.textDocuments.count == 1)
        #expect(list.textDocuments.first?.lines.contains(where: { $0.text == "/tmp" }) == true)
    }

    @Test func syntaxColorsFollowEveryTheme() {
        for theme in ColorTheme.allCases {
            #expect(theme.colors.count == ColorRole.allCases.count)
            #expect(theme.resolve(.syntaxString) != theme.resolve(.text))
            #expect(theme.resolve(.syntaxNumber) != theme.resolve(.text))
        }
    }
}
