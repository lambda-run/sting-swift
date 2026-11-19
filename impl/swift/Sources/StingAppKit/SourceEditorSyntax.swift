import AppKit
import StingRender

/// Syntax colors are temporary TextKit attributes. The attributed text storage
/// continues to own the original characters, editing, selection and undo.
package struct SourceEditorSyntax: Sendable {
    private struct Span: Sendable {
        let range: NSRange
        let ink: Ink
    }

    private let spans: [Span]

    package init(_ text: String, path: String?) {
        let source = text as NSString
        var lexer = SourceHighlighter(path: path)
        var spans: [Span] = []
        var start = 0
        while lexer.isEnabled, start < source.length, !Task.isCancelled {
            var end = 0, contentEnd = 0
            source.getLineStart(
                nil, end: &end, contentsEnd: &contentEnd,
                for: NSRange(location: start, length: 0))
            let line = source.substring(with: NSRange(location: start, length: contentEnd - start))
            var offset = start
            for run in lexer.highlight(line) {
                let length = run.text.utf16.count
                if run.ink != .text {
                    spans.append(Span(range: NSRange(location: offset, length: length), ink: run.ink))
                }
                offset += length
            }
            start = end
        }
        self.spans = spans
    }

    @MainActor package func apply(
        in range: NSRange, to layout: NSLayoutManager, theme: ColorTheme
    ) {
        // Find the first overlapping token without walking text above the viewport.
        var first = 0, end = spans.count
        while first < end {
            let middle = first + (end - first) / 2
            if NSMaxRange(spans[middle].range) <= range.location {
                first = middle + 1
            } else {
                end = middle
            }
        }
        for span in spans[first...] {
            guard span.range.location < NSMaxRange(range) else { break }
            let ink = theme.resolve(span.ink)
            layout.addTemporaryAttribute(
                .foregroundColor,
                value: NSColor(calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: ink.a),
                forCharacterRange: NSIntersectionRange(span.range, range))
        }
    }
}
