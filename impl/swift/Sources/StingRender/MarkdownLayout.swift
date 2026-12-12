import OneShotUI
import Foundation
import CoreText

/// Measured block/inline layout shared by rendering, selection and hit testing.
struct MarkdownLayout: Sendable {
    static let inset = UISpacing.md.points
    enum Style: Sendable, Hashable { case document, transcript, prompt }
    struct InlineSpan: Sendable {
        let run: Int
        let offset: Int
        let x: Double
        let width: Double
    }
    struct Row: Sendable {
        var text: String
        var y: Double
        var size: Double
        var ink: Ink
        var code: Bool
        var start: Int
        var offsets: [Int]?
        var runs: [StyledTextRun]? = nil
        /// Inline fragments share a visual line even when their font metrics differ.
        var lineY: Double? = nil
        var x = MarkdownLayout.inset
        var width: Double? = nil
        var inlineSpans: [InlineSpan] = []
    }
    struct CodeBlock: Sendable {
        var y: Double
        var height: Double = 0
        var language: String
        var text = ""
        var textStart = 0
    }
    struct SVGBlock: Sendable {
        var y: Double
        var source, code, id: String
        var mode: SVGPresentation.Mode
        var height, width: Double
        var codeLayout: SourcePreviewLayout?
        var textStart: Int
        var language = "SVG"
        var diagram: MermaidDiagram?
    }
    var svgBlocks: [SVGBlock] = []
    struct MediaBlock: Sendable {
        var y: Double
        var content: MediaContent
        var height: Double
    }
    struct TableBlock: Sendable {
        var y, height: Double
        var text: String
    }
    struct Link: Sendable { var url, label: String }
    struct Decoration: Sendable {
        var rect: Rect
        var ink: Ink
    }
    struct Formula: Sendable {
        var layout: MathTypesetting
        var raw: String
        var x, y, scale: Double
        var start: Int
        var block: Bool
    }
    var rows: [Row] = []
    var codeBlocks: [CodeBlock] = []
    var tables: [TableBlock] = []
    var links: [Link] = []
    var linkMap: [Int: Int] = [:]
    var media: [MediaBlock] = []
    var decorations: [Decoration] = []
    var formulas: [Formula] = []
    var text = ""
    var height = 16.0
    var wasCancelled = false
    private var cancellable = false
    private var style = Style.document
    var lineSpacing: Double { style == .document ? 1.65 : 1.4 }

    /// Navigation follows visible lines, not individual cells or inline fragments.
    /// Selection still uses the original rows and their exact text offsets.
    var navigationLines: [TranscriptLine] {
        let grouped = Dictionary(grouping: rows, by: { $0.lineY ?? $0.y })
        return grouped.keys.sorted().compactMap { y in
            let fragments = grouped[y]!.sorted { $0.x < $1.x }
            guard let first = fragments.first else { return nil }
            let inTable = tables.contains { y >= $0.y && y < $0.y + $0.height }
            return TranscriptLine(y: y,
                height: fragments.map { max(0, $0.y - y) + $0.size * lineSpacing }.max() ?? 0,
                text: fragments.map(\.text).joined(separator: inTable ? "\t" : ""),
                x: first.x, size: first.size, mono: first.code)
        }
    }

    init(_ markdown: String, width: Double, cancellable: Bool = false, style: Style = .document) {
        self.cancellable = cancellable
        self.style = style
        if style != .document { height = 2 }
        if style != .document, markdown.isEmpty {
            height = 0
            return
        }
        let sources = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(
            of: "\r", with: "\n"
        ).components(separatedBy: "\n")
        if style == .prompt {
            for (index, source) in sources.enumerated() {
                let literal = (index == 0 ? "› " : "  ") + source, start = text.utf16.count
                // Keep the prompt in the code font while wrapping at word boundaries.
                let run = StyledTextRun(literal, .text, style: TextStyle(code: true))
                for chunk in TextTypography.chunks(
                    runs: [run], width: max(1, width - 2 * Self.inset), size: 13, mono: false,
                    cancellable: cancellable)
                {
                    rows.append(
                        Row(
                            text: chunk.text, y: height, size: 13, ink: .text, code: true,
                            start: start + chunk.start, offsets: nil))
                    height += 13 * lineSpacing
                }
                text += literal + "\n"
            }
            height += 2
            return
        }
        var fence: (Character, Int)?, lexer = SourceHighlighter(path: nil), i = 0
        while i < sources.count {
            if cancellable && Task.isCancelled {
                wasCancelled = true
                return
            }
            let source = sources[i]
            i += 1
            let trimmed = source.drop(while: { $0 == " " })
            if source.count - trimmed.count <= 3, let marker = trimmed.first,
                marker == "`" || marker == "~"
            {
                let count = trimmed.prefix(while: { $0 == marker }).count,
                    suffix = trimmed.dropFirst(count)
                if let current = fence {
                    if marker == current.0, count >= current.1,
                        suffix.trimmingCharacters(in: .whitespaces).isEmpty
                    {
                        fence = nil
                        height += 10
                        codeBlocks[codeBlocks.count - 1].height = height - codeBlocks.last!.y
                        if let block = codeBlocks.last, block.language.lowercased() != "text",
                            let svg = block.language.lowercased() == "mermaid"
                                ? MermaidPreviewSource.encode(block.text)
                                : SVGPreviewSource.encode(block.text)
                        {
                            let language =
                                block.language.lowercased() == "mermaid" ? "Mermaid" : "SVG"
                            let id = String(svg.hashValue),
                                mode = SVGPresentation.shared.mode(for: String(svg.hashValue))
                            let diagram = language == "Mermaid" ? MermaidDiagram(block.text) : nil
                            let panelWidth = PreviewNavigation.shared.width(for: "block:" + id)
                                .resolve(max(0, width - 2 * Self.inset))
                            let bodyWidth = max(0, panelWidth - 16)
                            let codeWidth = max(1, mode == .sideBySide ? (bodyWidth - 8) / 2 : bodyWidth)
                            let previewHeight = diagram?.previewHeight(width: codeWidth) ?? 240
                            let header = 40.0
                            let codeLayout =
                                mode == .preview
                                ? nil
                                : SourcePreviewLayout(
                                    block.text,
                                    path: language == "Mermaid" ? "diagram.mmd" : "image.svg",
                                    width: codeWidth)
                            let sourceHeight = (codeLayout?.height ?? 0) + 40
                            let body: Double
                            switch mode {
                            case .preview: body = previewHeight
                            case .code: body = sourceHeight
                            case .sideBySide: body = max(previewHeight, sourceHeight)
                            case .stacked: body = previewHeight + 8 + sourceHeight
                            }
                            let newHeight = header + body + 8
                            rows.removeAll { $0.y >= block.y }
                            codeBlocks.removeLast()
                            height = block.y + newHeight
                            svgBlocks.append(
                                SVGBlock(
                                    y: block.y, source: svg, code: block.text, id: id, mode: mode,
                                    height: newHeight, width: panelWidth, codeLayout: codeLayout,
                                    textStart: block.textStart, language: language, diagram: diagram
                                ))
                        }
                        height += 12
                        continue
                    }
                } else if count >= 3, marker != "`" || !suffix.contains("`") {
                    let language = String(
                        suffix.trimmingCharacters(in: .whitespaces).split(separator: " ").first
                            ?? "")
                    fence = (marker, count)
                    codeBlocks.append(
                        CodeBlock(y: height, language: language, textStart: text.utf16.count))
                    let aliases = [
                        "python": "py", "javascript": "js", "typescript": "ts", "shell": "sh",
                        "bash": "sh", "markdown": "md",
                    ]
                    lexer = SourceHighlighter(path: "code." + (aliases[language] ?? language))
                    height += 38
                    continue
                }
            }
            if fence != nil {
                let start = text.utf16.count,
                    expanded = SourceTextRenderer.expandedSelectionLine(source)
                let runs = lexer.highlight(expanded.text)
                for chunk in TextTypography.chunks(
                    expanded.text, width: width - 60, size: 12.5, mono: true,
                    cancellable: cancellable)
                {
                    let offset = expanded.offsets[chunk.start]
                    let map = expanded.offsets[chunk.start...chunk.start + chunk.text.utf16.count]
                        .map { $0 - offset }
                    rows.append(
                        Row(
                            text: chunk.text, y: height, size: 12.5, ink: .text, code: true,
                            start: start + offset, offsets: map,
                            runs: UIInlineMarkdown.slice(
                                runs,
                                range: NSRange(
                                    location: chunk.start, length: chunk.text.utf16.count)), x: 28,
                            width: max(0, width - 56)))
                    height += 21
                }
                text += source + "\n"
                codeBlocks[codeBlocks.count - 1].text += source + "\n"
                continue
            }
            let mathLine = source.trimmingCharacters(in: .whitespaces)
            if mathLine.hasPrefix("$$") || mathLine.hasPrefix("\\[") {
                let opening = mathLine.hasPrefix("$$") ? "$$" : "\\[",
                    closing = opening == "$$" ? "$$" : "\\]"
                var expression = String(mathLine.dropFirst(2)), raw = source, closed = false
                if let end = expression.range(of: closing),
                    expression[end.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty
                {
                    expression = String(expression[..<end.lowerBound])
                    closed = true
                } else {
                    var cursor = i
                    while cursor < sources.count, cursor - i < 512, expression.utf8.count < 32_768 {
                        let line = sources[cursor]
                        cursor += 1
                        raw += "\n" + line
                        if let end = line.range(of: closing),
                            line[end.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty
                        {
                            expression += "\n" + line[..<end.lowerBound]
                            i = cursor
                            closed = true
                            break
                        }
                        expression += "\n" + line
                    }
                }
                if closed {
                    appendFormula(
                        expression.trimmingCharacters(in: .whitespacesAndNewlines), raw: raw,
                        width: width)
                    continue
                }
            }
            if let content = Self.mediaContent(source) {
                let h = content.height(width: width)
                media.append(.init(y: height, content: content, height: h))
                text += content.title + "\n"
                height += h + 12
                continue
            }
            if i < sources.count, source.contains("|"), Self.isTableDivider(sources[i]) {
                var lines = [source]
                i += 1
                while i < sources.count, sources[i].contains("|"),
                    !sources[i].trimmingCharacters(in: .whitespaces).isEmpty
                {
                    lines.append(sources[i])
                    i += 1
                }
                appendTable(lines, width: width)
                continue
            }
            if source.trimmingCharacters(in: .whitespaces).isEmpty {
                text += "\n"
                height += style == .document ? 10 : 5
                continue
            }
            if ["---", "***", "___"].contains(source.trimmingCharacters(in: .whitespaces)) {
                decorations.append(
                    .init(rect: Rect(Self.inset, height + UISpacing.sm.points, max(0, width - 2 * Self.inset), 1), ink: .line))
                height += 22
                continue
            }
            var body = source, size = style == .document ? 14.0 : 13.0, ink = Ink.text, x = Self.inset,
                bold = false, quote = false
            let heading = source.prefix(while: { $0 == "#" }).count
            if (1...6).contains(heading), source.dropFirst(heading).hasPrefix(" ") {
                body = String(source.dropFirst(heading + 1))
                size =
                    (style == .document ? [26.0, 21, 17, 15, 14, 14] : [20.0, 18, 16, 14, 13, 13])[
                        heading - 1]
                bold = true
                if !rows.isEmpty { height += style == .document ? 8 : 4 }
            } else if trimmed.hasPrefix("> ") {
                body = String(trimmed.dropFirst(2))
                ink = .muted
                x += UISpacing.md.points
                quote = true
            } else {
                let indent = source.count - trimmed.count
                if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                    body = String(trimmed.dropFirst(2))
                    x += Double(min(6, indent / 2)) * UISpacing.md.points
                    if body.hasPrefix("[ ] ") {
                        body = "☐ " + body.dropFirst(4)
                    } else if body.hasPrefix("[x] ") || body.hasPrefix("[X] ") {
                        body = "☑ " + body.dropFirst(4)
                    } else {
                        body = "• " + body
                    }
                } else if let match = trimmed.range(of: #"^\d+[.)] "#, options: .regularExpression)
                {
                    x += Double(min(6, indent / 2)) * UISpacing.md.points
                    body = String(trimmed[match.lowerBound...])
                }
            }
            let extracted = MathMarkup.inline(body)
            if !extracted.formulas.isEmpty {
                let top = height
                appendMathParagraph(extracted, ink: ink, bold: bold, size: size, x: x, width: width)
                if quote {
                    decorations.append(
                        .init(rect: Rect(Self.inset, top, UISpacing.xxs.points, max(20, height - top)), ink: .accent))
                }
                height += style == .document ? (bold ? 10 : 6) : (bold ? 5 : 2)
                continue
            }
            let runs = UIInlineMarkdown.parse(body, ink: ink, bold: bold)
            let plain = runs.map(\.text).joined()
            let top = height
            for chunk in TextTypography.chunks(
                runs: runs, width: width - x - Self.inset, size: size, mono: false, cancellable: cancellable
            ) {
                let subruns = UIInlineMarkdown.slice(
                    runs, range: NSRange(location: chunk.start, length: chunk.text.utf16.count))
                rows.append(
                    Row(
                        text: chunk.text, y: height, size: size, ink: ink, code: false,
                        start: text.utf16.count, offsets: nil, runs: subruns, x: x,
                        width: max(0, width - x - Self.inset)))
                text += chunk.text + "\n"
                height += size * lineSpacing
            }
            if plain.isEmpty { text += "\n" }
            if quote {
                decorations.append(
                    .init(rect: Rect(Self.inset, top, UISpacing.xxs.points, max(20, height - top)), ink: .accent))
            }
            height += style == .document ? (bold ? 10 : 6) : (bold ? 5 : 2)
        }
        if fence != nil {
            height += 10
            codeBlocks[codeBlocks.count - 1].height = height - codeBlocks.last!.y
        }
        height += style == .document ? 10 : 2
        if cancellable && Task.isCancelled {
            wasCancelled = true
            return
        }
        prepareInlineSpans()
    }

    private mutating func prepareInlineSpans() {
        var previous: (row: Int, end: Int, group: Int)?
        for index in rows.indices {
            if cancellable && Task.isCancelled {
                wasCancelled = true
                return
            }
            let row = rows[index]
            guard let runs = row.runs, !runs.isEmpty else { continue }
            let line = runs.contains { $0.style?.code == true || $0.style?.link != nil }
                ? CTLineCreateWithAttributedString(
                    TextTypography.attributed(runs, size: row.size, mono: row.code)) : nil
            var spans: [InlineSpan] = []
            var offset = 0
            for (runIndex, run) in runs.enumerated() {
                let end = offset + run.text.utf16.count
                defer { offset = end }
                if let line, run.style?.code == true || run.style?.link != nil {
                    let left = CTLineGetOffsetForStringIndex(line, offset, nil)
                    let right = CTLineGetOffsetForStringIndex(line, end, nil)
                    spans.append(InlineSpan(run: runIndex, offset: offset,
                        x: min(left, right), width: abs(right - left)))
                }
                guard let url = run.style?.link else {
                    previous = nil
                    continue
                }
                let continues: Bool
                if let last = previous, links[last.group].url == url {
                    let old = rows[last.row]
                    continues =
                        (last.row == index && last.end == offset)
                        || (last.row == index - 1 && offset == 0 && last.end == old.text.utf16.count
                            && abs(row.x - old.x) < 0.01
                            && abs(row.y - old.y - old.size * lineSpacing) < 0.01)
                } else {
                    continues = false
                }
                let group: Int
                if continues, let last = previous {
                    group = last.group
                    links[group].label += run.text
                } else {
                    group = links.count
                    links.append(Link(url: url, label: run.text))
                }
                linkMap[row.start + (row.offsets?[offset] ?? offset)] = group
                previous = (index, end, group)
            }
            if !spans.isEmpty { rows[index].inlineSpans = spans }
        }
    }

    private mutating func appendFormula(_ source: String, raw: String, width: Double) {
        let layout = MathTypesetting(source, size: 19), start = text.utf16.count
        guard layout.supported else {
            let y = height
            codeBlocks.append(
                CodeBlock(y: y, height: 0, language: "LaTeX", text: raw, textStart: start))
            height += 36
            var offset = 0
            for line in raw.components(separatedBy: "\n") {
                for chunk in TextTypography.chunks(
                    line, width: max(1, width - 56), size: 12.5, mono: true,
                    cancellable: cancellable)
                {
                    rows.append(
                        Row(
                            text: chunk.text, y: height, size: 12.5, ink: .text, code: true,
                            start: start + offset + chunk.start, offsets: nil, x: 28,
                            width: max(0, width - 56)))
                    height += 21
                }
                offset += line.utf16.count + 1
            }
            text += raw + "\n"
            codeBlocks[codeBlocks.count - 1].height = height - y + 12
            height += 24
            return
        }
        let scale = min(1, max(1, width - 48) / max(1, layout.width))
        formulas.append(
            Formula(
                layout: layout, raw: raw, x: max(Self.inset, (width - layout.width * scale) / 2),
                y: height + 6, scale: scale, start: start, block: true))
        text += raw + "\n"
        height += layout.height * scale + 42
    }
    private mutating func appendMathParagraph(
        _ extracted: (text: String, formulas: [MathMarkup.Formula]), ink: Ink, bold: Bool,
        size: Double, x: Double, width: Double
    ) {
        enum Item {
            case text(StyledTextRun, Double, Int)
            case math(MathTypesetting, MathMarkup.Formula, Double, Int, Double)
        }
        var items: [Item] = [], cursor = x, ascent = size, descent = size * 0.4, formulaIndex = 0
        func measure(_ run: StyledTextRun) -> Double {
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(TextTypography.attributed([run], size: size)), nil,
                nil, nil)
        }
        func fontAscent(_ run: StyledTextRun) -> Double {
            CTFontGetAscent(TextTypography.font(style: run.style, size: size)) + 2
        }
        func flush(_ state: inout MarkdownLayout) {
            guard !items.isEmpty else { return }
            let baseline = state.height + ascent
            for item in items {
                switch item {
                case .text(let run, let left, let start):
                    state.rows.append(
                        Row(
                            text: run.text, y: baseline - fontAscent(run), size: size, ink: ink,
                            code: false, start: start, offsets: nil, runs: [run],
                            lineY: state.height, x: left,
                            width: max(0, width - left - Self.inset)))
                case .math(let math, let source, let left, let start, let scale):
                    state.formulas.append(
                        Formula(
                            layout: math, raw: source.raw, x: left,
                            y: baseline - math.ascent * scale - 3, scale: scale, start: start,
                            block: false))
                }
            }
            state.height += max(size * state.lineSpacing, ascent + descent + 6)
            state.text += "\n"
            items = []
            cursor = x
            ascent = size
            descent = size * 0.4
        }
        func appendText(_ run: StyledTextRun, state: inout MarkdownLayout) {
            let value = run.text as NSString
            var offset = 0
            while offset < value.length {
                if width - Self.inset - cursor < max(4, size * 0.4), !items.isEmpty { flush(&state) }
                var remaining = run
                remaining.text = value.substring(from: offset)
                let chunks = TextTypography.chunks(
                    runs: [remaining], width: max(1, width - Self.inset - cursor), size: size,
                    mono: run.style?.code == true)
                guard let first = chunks.first, !first.text.isEmpty else { break }
                var piece = run
                piece.text = first.text
                items.append(.text(piece, cursor, state.text.utf16.count))
                state.text += piece.text
                cursor += measure(piece)
                ascent = max(ascent, fontAscent(piece))
                offset += piece.text.utf16.count
                if offset < value.length { flush(&state) }
            }
        }
        for run in UIInlineMarkdown.parse(extracted.text, ink: ink, bold: bold) {
            let parts = run.text.components(separatedBy: "\u{fffc}")
            for (i, part) in parts.enumerated() {
                if i > 0, formulaIndex < extracted.formulas.count {
                    let source = extracted.formulas[formulaIndex]
                    formulaIndex += 1
                    let math = MathTypesetting(source.source, size: size)
                    if !math.supported {
                        var literal = run
                        literal.text = source.raw
                        literal.style = TextStyle(code: true)
                        appendText(literal, state: &self)
                    } else {
                        let scale = min(1, max(1, width - x - Self.inset) / max(1, math.width)),
                            advance = math.width * scale + 5
                        if cursor + advance > width - Self.inset, !items.isEmpty { flush(&self) }
                        items.append(.math(math, source, cursor, text.utf16.count, scale))
                        text += source.raw
                        cursor += advance
                        ascent = max(ascent, math.ascent * scale + 3)
                        descent = max(descent, math.descent * scale + 3)
                    }
                }
                if !part.isEmpty {
                    var piece = run
                    piece.text = part
                    appendText(piece, state: &self)
                }
            }
        }
        flush(&self)
    }

    private mutating func appendTable(_ lines: [String], width: Double) {
        if cancellable && Task.isCancelled { return }
        let cells = lines.map(Self.tableCells), count = max(1, cells.map(\.count).max() ?? 1)
        let available = max(1, width - 2 * Self.inset), column = available / Double(count)
        let cellInset = UISpacing.sm.points
        let tableTop = height
        let copied =
            cells.map { row in
                if cancellable && Task.isCancelled { return "" }
                return (0..<count).map { c in
                    UIInlineMarkdown.parse(c < row.count ? row[c] : "").map(\.text).joined()
                }.joined(separator: "\t")
            }.joined(separator: "\n") + "\n"
        height += 38
        if count > 1, column < 96 {
            // Narrow tables become labelled records. Selection follows what is
            // visible; Copy table keeps the same TSV at every viewport width.
            let headers = cells.first ?? []
            let records = cells.count > 1 ? Array(cells.dropFirst()) : [[]]
            for (index, values) in records.enumerated() {
                if cancellable && Task.isCancelled { return }
                let top = height
                height += 10
                for c in 0..<count {
                    let header = UIInlineMarkdown.parse(c < headers.count ? headers[c] : "").map(
                        \.text
                    ).joined()
                    let label = header.isEmpty ? "Column \(c+1)" : header
                    let runs =
                        [StyledTextRun(label + ": ", .muted, style: TextStyle(bold: true))]
                        + UIInlineMarkdown.parse(c < values.count ? values[c] : "")
                    let content = runs.map(\.text).joined(), start = text.utf16.count
                    for chunk in TextTypography.chunks(
                        runs: runs, width: max(1, available - 2 * cellInset), size: 13, mono: false,
                        cancellable: cancellable)
                    {
                        rows.append(
                            Row(
                                text: chunk.text, y: height, size: 13, ink: .text, code: false,
                                start: start + chunk.start, offsets: nil,
                                runs: UIInlineMarkdown.slice(
                                    runs,
                                    range: NSRange(
                                        location: chunk.start, length: chunk.text.utf16.count)),
                                x: Self.inset + cellInset, width: max(0, available - 2 * cellInset)))
                        height += 21.45
                    }
                    text += content + "\n"
                    height += 5
                }
                height += 5
                text += "\n"
                if index % 2 == 0 {
                    decorations.append(
                        .init(rect: Rect(Self.inset, top, available, height - top), ink: .panel))
                }
                decorations.append(.init(rect: Rect(Self.inset, height - 1, available, 1), ink: .line))
            }
            tables.append(TableBlock(y: tableTop, height: height - tableTop, text: copied))
            height += 14
            return
        }
        for (r, values) in cells.enumerated() {
            if cancellable && Task.isCancelled { return }
            let top = height
            var bottom = top + 36
            for c in 0..<count {
                let runs = UIInlineMarkdown.parse(c < values.count ? values[c] : "", bold: r == 0)
                let content = runs.map(\.text).joined(), start = text.utf16.count
                var y = top + 9
                for chunk in TextTypography.chunks(
                    runs: runs, width: max(1, column - 2 * cellInset), size: 13, mono: false,
                    cancellable: cancellable)
                {
                    rows.append(
                        Row(
                            text: chunk.text, y: y, size: 13, ink: .text, code: false,
                            start: start + chunk.start, offsets: nil,
                            runs: UIInlineMarkdown.slice(
                                runs,
                                range: NSRange(
                                    location: chunk.start, length: chunk.text.utf16.count)),
                            x: Self.inset + cellInset + Double(c) * column, width: max(0, column - 2 * cellInset)))
                    y += 21.45
                }
                bottom = max(bottom, y + 9)
                text += content + (c == count - 1 ? "\n" : "\t")
            }
            if r == 0 || r % 2 == 0 {
                decorations.append(
                    .init(rect: Rect(Self.inset, top, available, bottom - top), ink: .raised))
            }
            decorations.append(.init(rect: Rect(Self.inset, bottom - 1, available, 1), ink: .line))
            for c in 0...count {
                decorations.append(
                    .init(rect: Rect(Self.inset + Double(c) * column, top, 1, bottom - top), ink: .line))
            }
            height = bottom
        }
        tables.append(TableBlock(y: tableTop, height: height - tableTop, text: copied))
        height += 14
    }
    private static func tableCells(_ value: String) -> [String] {
        var cells: [String] = [], cell = "", escaped = false, inCode = false
        var source = value.trimmingCharacters(in: .whitespaces)
        if source.hasPrefix("|") { source.removeFirst() }
        if source.hasSuffix("|") { source.removeLast() }
        for char in source {
            if escaped {
                cell.append(char)
                escaped = false
                continue
            }
            if char == "\\" {
                escaped = true
                cell.append(char)
                continue
            }
            if char == "`" { inCode.toggle() }
            if char == "|" && !inCode {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(char)
            }
        }
        cells.append(cell.trimmingCharacters(in: .whitespaces))
        return cells
    }
    private static func isTableDivider(_ value: String) -> Bool {
        let cells = tableCells(value)
        return !cells.isEmpty
            && cells.allSatisfy {
                $0.range(of: #"^:?-{3,}:?$"#, options: .regularExpression) != nil
            }
    }
    static func mediaContent(_ source: String) -> MediaContent? {
        let value = source.trimmingCharacters(in: .whitespaces)
        if let regex = try? NSRegularExpression(
            pattern: #"^!\[(.*?)\]\((?:<([^>]+)>|([^\s)]+))\)$"#),
            let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value))
        {
            let s = value as NSString,
                pathRange =
                    match.range(at: 2).location == NSNotFound
                    ? match.range(at: 3) : match.range(at: 2)
            return MediaContent(
                source: s.substring(with: pathRange), title: s.substring(with: match.range(at: 1)),
                kind: .image)
        }
        if value.hasPrefix("<video ") || value.hasPrefix("<audio ") || value.hasPrefix("<img "),
            let regex = try? NSRegularExpression(pattern: #"\bsrc\s*=\s*["']([^"']+)["']"#),
            let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value))
        {
            return MediaContent(
                source: (value as NSString).substring(with: match.range(at: 1)),
                kind: value.hasPrefix("<video")
                    ? .video : value.hasPrefix("<audio") ? .audio : .image)
        }
        return nil
    }
}
