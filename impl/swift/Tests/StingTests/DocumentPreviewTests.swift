import Foundation
import CoreText
import Testing
import StingProtocol
@testable import StingRender

struct DocumentPreviewTests {
    @Test func documentScrollStopsAtTheLastContentAndRejectsNonfiniteOffsets() throws {
        let source = String(repeating: "A paragraph to read.\n\n", count: 100) + "Last visible line"
        var bottom = DisplayList(width: 400, height: 160), first = bottom, nan = bottom
        MarkdownRenderer().draw(
            markdown: source, in: Rect(0, 0, 400, 160), scroll: 1_000_000, into: &bottom)
        MarkdownRenderer().draw(markdown: source, in: Rect(0, 0, 400, 160), scroll: 0, into: &first)
        MarkdownRenderer().draw(
            markdown: source, in: Rect(0, 0, 400, 160), scroll: .nan, into: &nan)
        #expect(bottom.textDocuments.first?.lines.last?.text == "Last visible line")
        #expect(!bottom.textDocuments.first!.lines.isEmpty)
        #expect(
            first.textDocuments.first?.lines.map(\.rect)
                == nan.textDocuments.first?.lines.map(\.rect))
    }
    @Test func identicalCodeBlocksHaveDistinctFocusAndExactCopyWhileClippedHeadersCannotAct() throws
    {
        let source =
            "```swift\n\tlet bee = \"🐝 café é\"\n```\n\n```swift\n\tlet bee = \"🐝 café é\"\n```"
        var frame = DisplayList(width: 300, height: 600)
        MarkdownRenderer().draw(
            markdown: source, in: Rect(0, 0, 300, 600), namespace: "fixture", into: &frame)
        let controls = frame.hits.filter(UIDocumentControls.isCopy)
        #expect(controls.count == 2 && controls[0].value == controls[1].value)
        #expect(controls[0].value == "\tlet bee = \"🐝 café é\"\n")
        #expect(controls[0].keyboardID != controls[1].keyboardID)
        #expect(
            controls.allSatisfy { $0.rect.height == 30 && Rect(0, 0, 300, 600).contains($0.rect) })
        var clipped = DisplayList(width: 300, height: 24)
        MarkdownRenderer().draw(
            markdown: source, in: Rect(0, 0, 300, 24), namespace: "fixture", into: &clipped)
        #expect(!clipped.hits.contains { $0.action == .copyText })
        let restored = try JSONDecoder().decode(DisplayList.self, from: JSONEncoder().encode(frame))
        #expect(
            restored.hits.filter(UIDocumentControls.isCopy).map(\.keyboardID)
                == controls.map(\.keyboardID))
    }
    @Test func narrowTablesBecomeReadableRecordsAndCopyTheSameTSV() throws {
        let source =
            "| Name | State | Owner | Region | Count | Note |\n| --- | --- | --- | --- | --- | --- |\n| Preview | Ready | Alex | East | 42 | **Long readable value café 👩🏽‍💻** |"
        var copies: [String] = []
        for width in [320.0, 1000] {
            var frame = DisplayList(width: width, height: 2000)
            MarkdownRenderer().draw(
                markdown: source, in: Rect(0, 0, width, 2000), namespace: "table", into: &frame)
            let action = try #require(
                frame.hits.first { $0.accessibility.label == "Copy table as tab-separated text" })
            copies.append(action.value)
            let document = try #require(frame.textDocuments.first)
            if width == 320 {
                #expect(
                    document.text.contains("Name: Preview") && document.text.contains("Count: 42"))
            } else {
                #expect(document.text.hasPrefix("Name\tState\tOwner"))
            }
            for line in document.lines {
                let raw = document.text as NSString
                #expect(
                    raw.substring(
                        with: NSRange(location: line.start, length: line.text.utf16.count))
                        == line.text)
                let measured = CTLineCreateWithAttributedString(
                    TextTypography.attributed(line.runs ?? [], size: line.size, mono: line.mono))
                #expect(
                    CTLineGetTypographicBounds(measured, nil, nil, nil) <= line.rect.width + 0.001)
            }
        }
        #expect(
            copies[0] == copies[1]
                && copies[0].contains("Name\tState\tOwner\tRegion\tCount\tNote\n"))
        #expect(copies[0].contains("Preview\tReady\tAlex\tEast\t42\tLong readable value café 👩🏽‍💻"))
    }
    @Test func documentColumnsPartialNoticeAndEmptyRecoveryUseRealResourceOwnership() throws {
        var note = ResourceNode(
            id: "note", title: "Document",
            content: .note(body: "# A readable document\n\nSome text."))
        note.textPreviewTruncated = true
        var wide = DisplayList(width: 1400, height: 600)
        RendererRegistry().draw(
            note, snapshot: WorkspaceSnapshot(nodes: [note]), in: Rect(0, 0, 1400, 600), scroll: 0,
            into: &wide)
        let document = try #require(wide.textDocuments.first)
        #expect(
            document.viewport.width == 820 && document.viewport.x == 290
                && document.viewport.y == 56)
        #expect(
            wide.hits.contains {
                $0.action == .feedbackStatus && $0.value.contains("Partial file preview")
            })
        note.content = .note(body: "")
        var empty = DisplayList(width: 320, height: 300)
        let owner = PaneControlTarget("pane", note.id)
        RendererRegistry().draw(
            note, snapshot: WorkspaceSnapshot(nodes: [note]), in: Rect(0, 0, 320, 300), scroll: 0,
            owner: owner.encoded, into: &empty)
        #expect(
            empty.hits.contains {
                $0.action == .resourceEdit && $0.value == owner.encoded
                    && $0.accessibility.label == "Start writing"
            })
        var hidden = DisplayList(width: 320, height: 300)
        UIDocumentPreview.draw("", owner: owner, in: Rect(0, -400, 320, 300), into: &hidden)
        #expect(!hidden.hits.contains { $0.action == .resourceEdit })
    }
    @Test func explicitlyChoosingMarkdownOverridesTheSourceFileExtension() {
        let node = ResourceNode(
            id: "source", title: "Source", content: .textFile(path: "a.swift", body: "# Heading"))
        var frame = DisplayList(width: 400, height: 300)
        RendererRegistry().draw(
            node, snapshot: WorkspaceSnapshot(nodes: [node]), in: Rect(0, 0, 400, 300), scroll: 0,
            view: .markdown, into: &frame)
        #expect(frame.textDocuments.first?.text == "Heading\n")
        #expect(!frame.hits.contains { UISourcePreview.isCopy($0) })
    }
}
