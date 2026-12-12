import OneShotUI
import Foundation
import CoreText

fileprivate struct PreparedSource: Sendable {
    struct Line: Sendable {
        let text: String
        let offsets: [Int]
        let runs: [StyledTextRun]
        let start: Int
        let ascii: Bool
    }
    let text: String
    let lines: [Line]
    init(_ text: String, syntax: SourceSyntax?) {
        let source = SourceTextLayout(text)
        self.text = source.text
        let original = text as NSString
        var originalStart = 0
        lines = source.lines.enumerated().map { index, line in
            let expanded = SourceTextRenderer.expandedSelectionLine(line)
            let length = line.utf16.count
            let runs = Self.runs(for: expanded, range: NSRange(location: originalStart, length: length), syntax: syntax)
            originalStart += length
            if originalStart < original.length {
                let crlf = original.character(at: originalStart) == 13 && originalStart + 1 < original.length
                    && original.character(at: originalStart + 1) == 10
                originalStart += crlf ? 2 : 1
            }
            return Line(
                text: expanded.text, offsets: expanded.offsets,
                runs: runs, start: source.starts[index],
                ascii: expanded.text.utf8.allSatisfy { $0 < 128 })
        }
    }

    private static func runs(
        for expanded: (text: String, offsets: [Int]), range: NSRange, syntax: SourceSyntax?
    ) -> [StyledTextRun] {
        guard let syntax else { return [StyledTextRun(expanded.text, .text)] }
        let text = expanded.text as NSString
        var runs: [StyledTextRun] = [], cursor = 0
        func append(until end: Int, ink: Ink) {
            guard cursor < end else { return }
            runs.append(StyledTextRun(text.substring(with: NSRange(location: cursor, length: end - cursor)), ink))
            cursor = end
        }
        syntax.forEachSpan(in: range) { span, ink in
            var end = cursor
            while end < text.length && expanded.offsets[end] < span.location - range.location { end += 1 }
            append(until: end, ink: .text)
            while end < text.length && expanded.offsets[end] < NSMaxRange(span) - range.location { end += 1 }
            append(until: end, ink: ink)
        }
        append(until: text.length, ink: .text)
        return runs
    }

}

/// Source text is literal, softly wrapped, and selectable using the original
/// UTF-16 offsets. A continuation never becomes a new numbered source line.
public struct SourcePreviewLayout: Sendable {
    private typealias Metrics = UISourceTextMetrics
    public struct Row: Sendable {
        public let text: String
        public let line: Int
        public let continuation: Bool
        public let start: Int
        public let offsets: [Int]
        public let runs: [StyledTextRun]
    }
    public let text: String
    public let lineCount: Int
    public let gutter: Double
    public let rows: [Row]
    fileprivate let prepared: PreparedSource
    fileprivate let unwrappedMinimumWidth: Double?
    private static let asciiAdvance: Double = {
        let font = TextTypography.font(size: Metrics.fontSize, mono: true)
        var character: UniChar = 87, glyph: CGGlyph = 0, advance = CGSize.zero
        CTFontGetGlyphsForCharacters(font, &character, &glyph, 1)
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        return max(1, advance.width)
    }()
    public var height: Double { Double(rows.count) * Metrics.rowHeight + 2 * Metrics.inset }
    public init(_ source: String, path: String?, width: Double, numbered: Bool = true, syntax: SourceSyntax? = nil) {
        self.init(prepared: PreparedSource(source, syntax: syntax), width: width, numbered: numbered)
    }
    fileprivate init(prepared: PreparedSource, width: Double, numbered: Bool = true) {
        self.prepared = prepared
        text = prepared.text
        lineCount = prepared.lines.count
        gutter = Metrics.gutter(lineCount: lineCount, numbered: numbered)
        let available = max(1, width - gutter - 2 * Metrics.inset)
        let columns = max(1, Int(floor(available / Self.asciiAdvance)))
        var result: [Row] = [], naturalWidth = 0.0, wrapped = false
        for (index, line) in prepared.lines.enumerated() {
            let runs = line.runs
            let chunks: [(text: String, start: Int)]
            if line.ascii {
                // Menlo's ASCII advance is fixed. Avoid thousands of Core Text
                // typesetters for ordinary source lines, including long ones.
                let text = line.text as NSString
                chunks =
                    text.length <= columns
                    ? [(line.text, 0)]
                    : stride(from: 0, to: text.length, by: columns).map { start in
                        (
                            text.substring(
                                with: NSRange(
                                    location: start, length: min(columns, text.length - start))),
                            start
                        )
                    }
                naturalWidth = max(naturalWidth, Double(text.length) * Self.asciiAdvance)
            } else {
                chunks = TextTypography.chunks(line.text, width: available, size: Metrics.fontSize, mono: true)
                if chunks.count == 1 {
                    let text = CTLineCreateWithAttributedString(
                        TextTypography.attributed(runs, size: Metrics.fontSize, mono: true))
                    naturalWidth = max(
                        naturalWidth, CTLineGetTypographicBounds(text, nil, nil, nil))
                }
            }
            wrapped = wrapped || chunks.count > 1
            for (part, chunk) in chunks.enumerated() {
                let original = line.offsets[chunk.start],
                    range = NSRange(location: chunk.start, length: chunk.text.utf16.count)
                result.append(
                    Row(
                        text: chunk.text, line: index + 1, continuation: part > 0,
                        start: line.start + original,
                        offsets: line.offsets[chunk.start...chunk.start + range.length].map {
                            $0 - original
                        }, runs: UIInlineMarkdown.slice(runs, range: range)))
            }
        }
        rows = result
        unwrappedMinimumWidth = wrapped ? nil : naturalWidth + gutter + 2 * Metrics.inset
    }
    public func scrollOffset(_ proposed: Double, height: Double) -> Double {
        min(max(0, proposed.isFinite ? proposed : 0), max(0, self.height - max(0, height)))
    }
    public func scrollOffset(forLine line: Int, height: Double) -> Double {
        let target = min(max(0, line), max(0, lineCount - 1)) + 1
        let row = rows.firstIndex { $0.line == target } ?? 0
        return scrollOffset(Metrics.inset + Double(row) * Metrics.rowHeight, height: height)
    }
    public func draw(
        in rect: Rect, scroll: Double, lineNumbers: LineNumberMode = .absolute,
        activeLine: Int? = nil, into list: inout DisplayList
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let offset = scrollOffset(scroll, height: rect.height)
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        let displayGutter = lineNumbers == .off ? Metrics.gutter(lineCount: lineCount, numbered: false) : gutter
        let rowHeight = Metrics.rowHeight, inset = Metrics.inset, fontSize = Metrics.fontSize
        if lineNumbers != .off {
            list.commands.append(
                .line(
                    rect.x + displayGutter, rect.y,
                    rect.x + displayGutter, rect.y + rect.height, 1, .line))
        }
        var selection: [SelectableLine] = []
        let first = max(0, Int(floor((offset - inset) / rowHeight))),
            end = min(rows.count, Int(ceil((offset + rect.height - inset) / rowHeight)) + 1)
        if first < end {
            let active = activeLine.map { min(max(0, $0), lineCount - 1) }

            for index in first..<end {
                let row = rows[index], y = rect.y + inset + Double(index) * rowHeight - offset
                guard y + rowHeight > rect.y, y < rect.y + rect.height else { continue }
                let current = row.line - 1 == active
                if current {
                    list.fill(Rect(rect.x, y, rect.width, rowHeight), .selected.opacity(0.4))
                }
                if lineNumbers != .off, row.continuation {
                    list.commands.append(
                        .icon(Rect(rect.x + gutter - 20, y + 5, 9, 9), .chevronRight, .muted))
                } else if lineNumbers != .off {
                    list.commands.append(
                        .rightText(
                            Rect(rect.x + 4, y, gutter - 14, rowHeight),
                            active.map { lineNumbers.label(row: row.line - 1, active: $0) } ?? String(row.line), fontSize,
                            current ? .accent : .muted, true
                        ))
                }
                let box = Rect(
                    rect.x + displayGutter + inset, y, max(0, rect.width - displayGutter - 2 * inset), rowHeight)
                list.commands.append(.styledText(box, row.runs, fontSize, true))
                selection.append(
                    SelectableLine(
                        rect: box, text: row.text, start: row.start, size: fontSize, mono: true,
                        offsets: row.offsets, runs: row.runs))
            }
        }
        list.textDocuments.append(SelectableDocument(text: text, viewport: rect, lines: selection))
    }
}

/// A small, locked cache keeps wrapping and highlighting out of animation frames.
/// Layouts retain semantic inks, so palette changes do not invalidate the cache.
private final class SourcePreviewCache: @unchecked Sendable {
    struct Key: Hashable {
        let text: String
        let path: String?
        let width: Double
        let numbered: Bool
        let revision: UUID?
    }
    private let lock = NSLock()
    private var entries: [Key: SourcePreviewLayout] = [:]
    private var order: [Key] = []
    private var bytes = 0
    func layout(_ text: String, path: String?, width: Double, numbered: Bool, syntax: SourceSyntax? = nil) -> SourcePreviewLayout
    {
        let key = Key(text: text, path: path, width: width, numbered: numbered, revision: syntax?.revision)
        let match = lock.withLock { () -> (SourcePreviewLayout?, PreparedSource?) in
            if let exact = entries[key] { return (exact, nil) }
            var prepared: PreparedSource?
            // An unwrapped document has identical rows at any width where its
            // longest line still fits. Reuse it during pane resize animation.
            for previous in order.reversed() where previous.text == text && previous.path == path && previous.revision == key.revision {
                if let layout = entries[previous] {
                    if previous.numbered == numbered, let minimum = layout.unwrappedMinimumWidth,
                        width >= minimum
                    {
                        return (layout, nil)
                    }
                    prepared = layout.prepared
                }
            }
            return (nil, prepared)
        }
        if let value = match.0 { return value }
        let
            value = SourcePreviewLayout(
                prepared: match.1 ?? PreparedSource(text, syntax: syntax), width: width,
                numbered: numbered),
            size = text.utf8.count
        guard size <= 8 * 1024 * 1024 else { return value }
        lock.withLock {
            if entries[key] != nil { return }
            while !order.isEmpty && (order.count >= 8 || bytes + size > 8 * 1024 * 1024) {
                let removed = order.removeFirst()
                entries.removeValue(forKey: removed)
                bytes -= removed.text.utf8.count
            }
            entries[key] = value
            order.append(key)
            bytes += size
        }
        return value
    }
}

public enum UISourcePreview {
    private static let cache = SourcePreviewCache()
    package static func headerHeight(in rect: Rect, truncated: Bool = false) -> Double {
        rect.height >= 88 && rect.width >= 120 ? (truncated ? 60 : 40) : 0
    }

    public static func moveLine(
        in source: String, path: String?, viewport: Rect, truncated: Bool,
        lineNumbers: LineNumberMode, currentLine: Int?, scroll: Double,
        by delta: Int = 0, to target: Int? = nil, halfPages: Int = 0, center: Bool = false
    ) -> (line: Int, scroll: Double)? {
        let height = viewport.height - headerHeight(in: viewport, truncated: truncated)
        guard !source.isEmpty, viewport.width.isFinite, viewport.width > 0,
            height.isFinite, height > 0 else { return nil }
        let layout = cache.layout(
            source, path: path, width: viewport.width, numbered: lineNumbers != .off)
        let offset = layout.scrollOffset(scroll, height: height)
        let rowHeight = UISourceTextMetrics.rowHeight
        let inset = UISourceTextMetrics.inset
        let first = max(0, min(layout.rows.count - 1, Int(floor((offset - inset) / rowHeight))))
        let lastLine = layout.lineCount - 1
        let current = min(max(0, currentLine ?? layout.rows[first].line - 1), lastLine)
        let amount = halfPages == 0 ? delta : max(1, Int(height / (2 * rowHeight))) * halfPages
        let line = target.map { min(max(0, $0), lastLine) }
            ?? (current + max(-current, min(lastLine - current, amount)))
        let row = layout.rows.firstIndex { $0.line == line + 1 } ?? 0
        let top = inset + Double(row) * rowHeight
        let proposed = offset + height / 2 * Double(halfPages)
        let next = center ? top + (rowHeight - height) / 2 : min(top, max(proposed, top + rowHeight - height))
        return (line, layout.scrollOffset(next, height: height))
    }

    public static func language(path: String?) -> String {
        guard let path else { return "Plain text" }
        let file = URL(fileURLWithPath: path), name = file.lastPathComponent.lowercased(),
            ext = file.pathExtension.lowercased()
        if name == "dockerfile" { return "Dockerfile" }
        if name == "makefile" { return "Makefile" }
        return [
            "swift": "Swift", "py": "Python", "js": "JavaScript", "jsx": "JavaScript",
            "ts": "TypeScript", "tsx": "TypeScript",
            "go": "Go", "rs": "Rust", "c": "C", "h": "C", "cpp": "C++", "hpp": "C++",
            "cc": "C++", "cxx": "C++", "hh": "C++", "hxx": "C++", "json": "JSON", "jsonc": "JSONC",
            "sh": "Shell", "bash": "Shell", "zsh": "Shell",
            "md": "Markdown", "yaml": "YAML", "yml": "YAML", "toml": "TOML", "css": "CSS",
            "html": "HTML", "z": "Zen", "zh": "Zen", "zen": "Zen",
        ][ext] ?? "Plain text"
    }
    public static func isCopy(_ hit: HitRegion) -> Bool {
        hit.action == .copyText
            && ["Copy source", "Copy preview"].contains(hit.accessibility.label ?? "")
    }

    package static func drawHeader(
        path: String?, lineCount: Int, copyValue: String, in rect: Rect, focused: Bool = false,
        truncated: Bool = false, copyAction: HitAction = .copyText, into list: inout DisplayList
    ) {
        let height = headerHeight(in: rect, truncated: truncated)
        guard height > 0 else { return }
        let copy = Rect(rect.x + rect.width - 88, rect.y + 5, 76, 30)
        let caption = language(path: path) + (truncated
            ? " · Preview"
            : " · \(lineCount) \(lineCount == 1 ? "line" : "lines")")
        list.text(
            caption, rect.x + 14, rect.y + 12, max(0, rect.width - 112), size: 10, ink: .muted)
        let first = list.hits.count
        UIControls.button(
            "Copy", in: copy,
            state: copyValue.isEmpty ? .disabled : (focused ? .focused : .normal),
            action: copyAction, value: copyValue,
            accessibilityLabel: truncated ? "Copy preview" : "Copy source",
            fillsBackground: false, into: &list)
        let visible = copy.clipped(to: Rect(0, 0, list.width, list.height))
        if visible.width < 48 || visible.height < 24 {
            list.hits.removeSubrange(first...)
        } else {
            for index in first..<list.hits.count { list.hits[index].rect = visible }
        }
        list.commands.append(
            .line(rect.x, rect.y + height, rect.x + rect.width, rect.y + height, 1, .line))
        if truncated {
            list.text(
                "Partial file preview", rect.x + 14, rect.y + 36, max(0, rect.width - 28),
                size: 10, ink: .warning)
        }
    }
    public static func draw(
        _ source: String, path: String?, in rect: Rect, scroll: Double = 0, focused: Bool = false,
        truncated: Bool = false, lineNumbers: LineNumberMode = .absolute, activeLine: Int? = nil, syntax: SourceSyntax? = nil,
        into list: inout DisplayList
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let header = headerHeight(in: rect, truncated: truncated)
        let body = Rect(rect.x, rect.y + header, rect.width, max(0, rect.height - header))
        let layout = cache.layout(
            source, path: path, width: body.width, numbered: lineNumbers != .off, syntax: syntax)
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        drawHeader(
            path: path, lineCount: layout.lineCount, copyValue: source, in: rect, focused: focused,
            truncated: truncated, into: &list)
        if truncated {
            let status = Rect(rect.x, rect.y, rect.width, min(60, rect.height)).clipped(
                to: Rect(0, 0, list.width, list.height))
            if status.width > 0, status.height > 0 {
                list.hits.append(
                    HitRegion(
                        status, .feedbackStatus,
                        "This preview contains the beginning of the file. Copy includes only this preview. Open the editor to read the complete text.",
                        accessibility: .init(label: "Partial source preview")))
            }
        }
        if source.isEmpty {
            UIContentState.draw(
                "Empty file", detail: "There is no text to display.", icon: .artifact, in: body,
                into: &list)
        } else {
            layout.draw(
                in: body, scroll: scroll, lineNumbers: lineNumbers, activeLine: activeLine,
                into: &list)
        }
    }
}
