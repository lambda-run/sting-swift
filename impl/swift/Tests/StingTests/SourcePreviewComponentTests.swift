import Foundation
import CoreText
import Testing
import StingProtocol
import StingRender
import ZenLanguage

struct SourcePreviewComponentTests {
    @Test(arguments: [160.0, 300, 900])
    func wrappingRetainsEveryCharacterAndOriginalSelectionOffsets(width: Double) {
        let original =
            "/* a comment that continues\r\n\tand ends here */ let text = \"👩🏽‍💻 café é \(String(repeating:"long ",count:25))\"\r\n\r\nprint(text)"
        let raw = original as NSString
        let syntax = SourceSyntax(semanticTokens: [
            (raw.range(of: "\tand ends here */"), "comment"), (raw.range(of: "let"), "keyword"),
            (raw.range(of: "print"), "function")
        ])
        let layout = SourcePreviewLayout(original, path: "example.swift", width: width, syntax: syntax)
        #expect(layout.rows.last?.runs.first?.ink == .source(.function))
        let logical = SourceTextLayout(original)
        #expect(layout.text == logical.text && layout.lineCount == 4)
        for index in 0..<logical.lines.count {
            let rows = layout.rows.filter { $0.line == index + 1 }
            #expect(
                rows.map(\.text).joined() == SourceTextRenderer.expandTabs(logical.lines[index]))
            #expect(
                rows.first?.continuation == false && rows.dropFirst().allSatisfy(\.continuation))
            for row in rows {
                #expect(
                    row.runs.map(\.text).joined() == row.text
                        && row.offsets.count == row.text.utf16.count + 1)
                #expect(zip(row.offsets, row.offsets.dropFirst()).allSatisfy { $0 <= $1 })
                #expect(
                    row.start >= logical.starts[index]
                        && row.start + row.offsets.last! <= logical.starts[index]
                            + logical.lines[index].utf16.count
                )
                #expect(!row.text.contains("�"))
                let measured = CTLineCreateWithAttributedString(
                    TextTypography.attributed(row.runs, size: 12, mono: true))
                #expect(
                    CTLineGetTypographicBounds(measured, nil, nil, nil) <= width - layout.gutter
                        - 24 + 0.001)
            }
        }
        #expect(
            layout.rows.filter { $0.line == 2 }.flatMap(\.runs).contains {
                $0.text.contains("let") && $0.ink == .source(.keyword)
            })
        #expect(layout.rows.filter { $0.line == 2 }.first?.runs.first?.ink == .source(.comment))
        if width < 900 { #expect(layout.rows.count > layout.lineCount) }
    }
    @Test func zenPreviewRendersGrammarTokens() {
        for name in ["emit_c.z", "ast.zh", "old.zen"] {
            #expect(UISourcePreview.language(path: name) == "Zen")
        }
        let source = "// 🍯\r\n\tf = () u8 { 42 }"
        let syntax = SourceSyntax(semanticTokens: ZenDocument(source).tokens.map { ($0.range, $0.type) })
        let layout = SourcePreviewLayout(source, path: "test.z", width: 400, syntax: syntax)
        let runs = layout.rows.flatMap(\.runs)
        #expect(runs.contains { $0.text == "// 🍯" && $0.ink == .source(.comment) })
        #expect(runs.contains { $0.text == "f" && $0.ink == .source(.function) })
        #expect(runs.contains { $0.text == "42" && $0.ink == .source(.number) })
    }

    @Test func sameFileSwitchesBetweenPlainAndSemanticPreview() throws {
        let source = "let symbol = 1"
        let range = (source as NSString).range(of: "symbol")
        let syntax = SourceSyntax(semanticTokens: [(range, "function")])
        for response in [nil, syntax, nil] {
            var frame = DisplayList(width: 400, height: 200)
            UISourcePreview.draw(source, path: "a.swift", in: Rect(0, 0, 400, 200), syntax: response, into: &frame)
            let runs = try #require(frame.textDocuments.first?.lines.first?.runs)
            #expect(runs.filter { $0.ink != .text }.map(\.text) == (response == nil ? [] : ["symbol"]))
        }
    }
    @Test func sourceCopyUsesOriginalLineEndingsAndClippedControlsStayInBounds() throws {
        let source = "\tlet value = \"café 🐝\"\r\nprint(value)\r\n"
        var frame = DisplayList(width: 320, height: 300)
        UISourcePreview.draw(source, path: "a.swift", in: Rect(0, 0, 320, 300), into: &frame)
        let action = try #require(frame.hits.first { $0.action == .copyText })
        #expect(action.value == source && action.accessibility.label == "Copy source")
        #expect(
            frame.textDocuments.first?.text == source.replacingOccurrences(of: "\r\n", with: "\n"))
        var selection = TextSelection(document: frame.textDocuments.first!, offset: 0)
        selection.focus = selection.text.utf16.count
        #expect(selection.selectedText == frame.textDocuments.first?.text)
        for rect in [Rect(0, -40, 320, 300), Rect(0, 0, 90, 90), Rect(0, 0, 320, 60)] {
            var clipped = DisplayList(width: 320, height: 300)
            UISourcePreview.draw(source, path: "a.swift", in: rect, into: &clipped)
            #expect(!clipped.hits.contains { $0.action == .copyText })
        }
        var empty = DisplayList(width: 320, height: 300)
        UISourcePreview.draw("", path: "a.swift", in: Rect(0, 0, 320, 300), into: &empty)
        #expect(
            empty.hits.contains { $0.accessibility.label == "Empty file" }
                && !empty.hits.contains { $0.action == .copyText })
    }
    @Test func sourceScrollingClampsAndNumbersOnlyLogicalLines() {
        let source = (1...1000).map { "let line\($0) = \($0)" }.joined(separator: "\n")
        let layout = SourcePreviewLayout(source, path: "a.swift", width: 200)
        var frame = DisplayList(width: 200, height: 100)
        layout.draw(in: Rect(0, 0, 200, 100), scroll: 1_000_000, into: &frame)
        let numbers = frame.commands.compactMap {
            if case .rightText(_, let value, _, _, _) = $0 { return value }
            return nil
        }
        #expect(numbers.last == "1000" && numbers.count <= 6)
        #expect(frame.textDocuments.first?.lines.last?.start ?? 0 > 0)
        #expect(
            layout.scrollOffset(.nan, height: 100) == 0
                && layout.scrollOffset(-20, height: 100) == 0)
    }
    @Test func registryAdoptsSharedSourceAndLeafMessagesKeepResponseStatus() {
        let node = ResourceNode(
            id: "source", title: "Code",
            content: .textFile(path: "/tmp/a.swift", body: "let value = 1"))
        for kind in [ResourceViewKind.automatic, .text] {
            var frame = DisplayList(width: 320, height: 300)
            RendererRegistry().draw(
                node, snapshot: WorkspaceSnapshot(nodes: [node]), in: Rect(0, 0, 320, 300),
                scroll: 0, view: kind, into: &frame)
            #expect(
                frame.hits.contains {
                    $0.accessibility.label == "Copy source" && $0.value == node.content.text
                })
            #expect(frame.textDocuments.first?.id.hasPrefix(node.id + ":") == true)
        }
        let reply = ResourceNode(
            id: "reply", title: "Model", content: .message(role: .assistant, body: ""),
            status: .failed)
        var frame = DisplayList(width: 320, height: 300)
        RendererRegistry().draw(
            reply, snapshot: WorkspaceSnapshot(nodes: [reply]), in: Rect(0, 0, 320, 300), scroll: 0,
            into: &frame)
        #expect(frame.hits.contains { $0.accessibility.label == "Assistant · Failed" })
        #expect(
            frame.textDocuments.first?.text.split(whereSeparator: \.isWhitespace).joined(
                separator: " "
            ).contains("couldn’t be completed") == true)
    }
    @Test func partialPreviewsIdentifyTheCopyScopeWithoutCoveringItsButton() throws {
        var node = ResourceNode(
            id: "source", title: "Large source",
            content: .textFile(path: "a.swift", body: "let retained = 1"))
        node.textPreviewTruncated = true
        var frame = DisplayList(width: 300, height: 240)
        RendererRegistry().draw(
            node, snapshot: WorkspaceSnapshot(nodes: [node]), in: Rect(0, 0, 300, 240), scroll: 0,
            view: .text, into: &frame)
        let action = try #require(frame.hits.first(where: UISourcePreview.isCopy))
        #expect(action.accessibility.label == "Copy preview" && action.value == node.content.text)
        #expect(
            frame.hits.contains {
                $0.accessibility.label == "Partial source preview"
                    && $0.value.contains("Copy includes only this preview")
            })
        #expect(frame.hit(x: action.rect.x + 2, y: action.rect.y + 2)?.action == .copyText)
    }
    @Test func resizingSourceNeverReusesRowsThatNoLongerFit() throws {
        let source = "let text = \"" + String(repeating: "a", count: 80) + "\""
        for width in [900.0, 400, 160, 300, 900] {
            var frame = DisplayList(width: width, height: 2000)
            UISourcePreview.draw(source, path: "a.swift", in: Rect(0, 0, width, 2000), into: &frame)
            let document = try #require(frame.textDocuments.first)
            #expect(document.lines.map(\.text).joined() == source)
            for line in document.lines {
                let measured = CTLineCreateWithAttributedString(
                    TextTypography.attributed(line.runs ?? [], size: 12, mono: true))
                #expect(
                    CTLineGetTypographicBounds(measured, nil, nil, nil) <= line.rect.width + 0.001)
            }
        }
    }
}
