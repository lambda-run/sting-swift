import Foundation
import CoreText
import Testing
import StingProtocol
import StingRender

struct MarkdownRenderingTests {
    private func document(_ source: String, width: Double = 300, scroll: Double = 0) throws
        -> SelectableDocument
    {
        var frame = DisplayList(width: width, height: 600)
        MarkdownRenderer().draw(
            markdown: source, in: Rect(0, 0, width, 600), scroll: scroll, into: &frame)
        return try #require(frame.textDocuments.first)
    }

    @Test func codeCopyPreservesIndentationTabsBlankLinesAndLongLines() throws {
        let code =
            "def hello(name):\n    if name:\n\t\treturn \"Hello, 🐝 \" + name\n\n    return \"\(String(repeating: "long ", count: 40))\""
        let rendered = try document("```python\n" + code + "\n```", width: 180)
        #expect(rendered.text == code + "\n")
        #expect(rendered.lines.contains { $0.text.hasPrefix("    if") })
        for line in rendered.lines {
            #expect(line.mono)
            #expect(line.documentOffset(at: line.text.utf16.count) <= rendered.text.utf16.count)
        }
        let tab = try #require(rendered.lines.first { $0.text.hasPrefix("        return") })
        #expect(tab.documentOffset(at: 8) - tab.start == 2)
    }

    @Test func longerFencesContainShorterFencesAndRejectFalseClosers() throws {
        let source =
            "````markdown\n```swift\n    let value = 1\n```\n```` not a closer\n````\nAfter"
        let rendered = try document(source)
        #expect(rendered.text.contains("```swift\n    let value = 1\n```\n```` not a closer\n"))
        #expect(rendered.lines.first { $0.text == "```swift" }?.mono == true)
        #expect(rendered.lines.first { $0.text == "After" }?.mono == false)
    }

    @Test func tildeFencesAndCRLFAreSupported() throws {
        let rendered = try document("~~~js\r\n    return 1\r\n~~~\r\nDone")
        #expect(rendered.text == "    return 1\nDone\n")
        #expect(rendered.lines.first?.mono == true)
        #expect(rendered.lines.last?.mono == false)
    }

    @Test func wrappingUsesGlyphWidthsAndNeverDropsUnicode() throws {
        let source = "WWWWWWWW iiiiiiii 👩🏽‍💻 café é 中文 " + String(repeating: "W", count: 70)
        let lines = MarkdownRenderer.wrap(source, width: 120, size: 12.5)
        #expect(lines.joined() == source)
        let font = TextTypography.font(size: 12.5)
        for line in lines {
            let text = NSAttributedString(
                string: line,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            #expect(
                CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil)
                    <= 120.01)
        }
        #expect(
            MarkdownRenderer.wrap(String(repeating: "W", count: 40), width: 120, size: 12.5).count
                > MarkdownRenderer.wrap(String(repeating: "i", count: 40), width: 120, size: 12.5)
                .count)
    }

    @Test func codeHeightIncludesBlankRowsAndSelectionSurvivesScrolling() throws {
        let source = "```\n    first\n\n    last\n```"
        let full = try document(source)
        let scrolled = try document(source, scroll: 35)
        #expect(full.text == scrolled.text)
        #expect(full.lines.count == 3)
        let bottom = try #require(full.lines.last)
        #expect(
            MarkdownRenderer.height(markdown: source, width: 300) >= bottom.rect.y
                + bottom.rect.height)
    }
}
