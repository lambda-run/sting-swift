import OneShotUI
import Foundation
import CoreText
import StingProtocol

public protocol ContentRenderer: Sendable {
    func draw(
        node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double,
        into list: inout DisplayList)
}

public struct MarkdownRenderer: ContentRenderer {
    public enum Style: Sendable {
        case document, transcript, prompt

        fileprivate var layoutStyle: MarkdownLayout.Style {
            switch self {
            case .document: .document
            case .transcript: .transcript
            case .prompt: .prompt
            }
        }
    }
    private static let cache = MarkdownLayoutCache()
    public struct Prepared: Sendable {
        public let svgRevision: Int = SVGPresentation.shared.revision
        public let source: String
        public let width: Double
        let layout: MarkdownLayout
        var presentationIsCurrent: Bool {
            layout.svgBlocks.isEmpty || svgRevision == SVGPresentation.shared.revision
        }
        public var text: String { layout.text }
        public var height: Double { layout.height }
        fileprivate init(source: String, width: Double, layout: MarkdownLayout) {
            self.source = source
            self.width = width
            self.layout = layout
        }
    }
    public static func cached(markdown: String, width: Double) -> Prepared? {
        cache.cached(markdown, width: width).map {
            Prepared(source: markdown, width: width, layout: $0)
        }
    }
    public static func prepare(markdown: String, width: Double, style: Style = .document)
        -> Prepared?
    {
        guard width.isFinite, width > 0, !Task.isCancelled else { return nil }
        let layout = cache.layout(
            markdown, width: width, cancellable: true, style: style.layoutStyle)
        guard !Task.isCancelled, !layout.wasCancelled else { return nil }
        return Prepared(source: markdown, width: width, layout: layout)
    }
    public init() {}
    public func draw(
        prepared: Prepared, in rect: Rect, scroll: Double = 0, namespace: String = "",
        into list: inout DisplayList
    ) {
        draw(layout: prepared.layout, in: rect, scroll: scroll, namespace: namespace, into: &list)
    }
    /// Selection and drawing consume the same measured rows.
    static func selectableText(markdown: String, width: Double) -> String {
        cache.layout(markdown, width: width).text
    }
    public func draw(
        node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double,
        into list: inout DisplayList
    ) {
        draw(markdown: node.content.text, in: rect, scroll: scroll, namespace: node.id, into: &list)
    }
    public func draw(
        markdown: String, in rect: Rect, scroll: Double = 0, namespace: String = "",
        into list: inout DisplayList
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        draw(
            layout: Self.cache.layout(markdown, width: rect.width), in: rect, scroll: scroll,
            namespace: namespace, into: &list)
    }
    func draw(
        layout: MarkdownLayout, in rect: Rect, scroll: Double, namespace: String = "",
        into list: inout DisplayList
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let scroll = min(max(0, scroll.isFinite ? scroll : 0), max(0, layout.height - rect.height))
        let inset = MarkdownLayout.inset
        let blockWidth = max(0, rect.width - 2 * inset)
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        var selections: [SelectableLine] = []
        for (index, formula) in layout.formulas.enumerated() {
            let y = rect.y + formula.y - scroll, h = formula.layout.height * formula.scale
            guard y + h >= rect.y, y < rect.y + rect.height else { continue }
            formula.layout.draw(x: rect.x + formula.x, y: y, scale: formula.scale, into: &list)
            let box = Rect(rect.x + formula.x, y, formula.layout.width * formula.scale, h)
            selections.append(
                SelectableLine(
                    rect: box, text: formula.raw, start: formula.start, size: 14, mono: false,
                    offsets: nil, runs: nil))
            if formula.block {
                let width = min(30, blockWidth)
                UIDocumentControls.copy(
                    "Copy LaTeX", label: "Copy equation as LaTeX", value: formula.raw,
                    id: UIDocumentControls.identity(
                        namespace: namespace, kind: "equation", index: index),
                    in: Rect(rect.x + rect.width - inset - width, y + h + 3, width, 30),
                    viewport: rect, iconOnly: true, into: &list)
            }
        }
        for block in layout.svgBlocks {
            let box = Rect(
                rect.x + inset + max(0, (blockWidth - block.width) / 2),
                rect.y + block.y - scroll, min(blockWidth, block.width), block.height)
            guard box.y + box.height >= rect.y, box.y < rect.y + rect.height else { continue }
            let firstDocument = list.textDocuments.count
            SVGPresentation.draw(
                source: block.source, code: block.code, id: block.id, mode: block.mode,
                codeLayout: block.codeLayout, language: block.language, diagram: block.diagram,
                in: box, viewport: rect, into: &list)
            for index in firstDocument..<list.textDocuments.count {
                list.textDocuments[index].text = layout.text
                for line in list.textDocuments[index].lines.indices {
                    list.textDocuments[index].lines[line].start += block.textStart
                }
            }
        }
        for (index, block) in layout.codeBlocks.enumerated() {
            let box = Rect(
                rect.x + inset, rect.y + block.y - scroll, blockWidth, block.height)
            guard box.y + box.height >= rect.y, box.y < rect.y + rect.height else { continue }
            UIDocumentBlock.draw(
                title: block.language.isEmpty ? "Code" : block.language,
                copyLabel: block.language.isEmpty ? "Copy code" : "Copy \(block.language) code",
                text: block.text,
                id: UIDocumentControls.identity(namespace: namespace, kind: "code", index: index),
                in: box, viewport: rect, into: &list)
        }
        for (index, table) in layout.tables.enumerated() {
            let box = Rect(
                rect.x + inset, rect.y + table.y - scroll, blockWidth, table.height)
            UIDocumentBlock.draw(
                title: "Table", copyTitle: "Copy table",
                copyLabel: "Copy table as tab-separated text", text: table.text,
                id: UIDocumentControls.identity(namespace: namespace, kind: "table", index: index),
                in: box, viewport: rect, into: &list)
        }
        for decoration in layout.decorations {
            var box = decoration.rect
            box.x += rect.x
            box.y += rect.y - scroll
            if box.y + box.height >= rect.y, box.y < rect.y + rect.height {
                list.fill(box, decoration.ink)
            }
        }
        for (index, block) in layout.media.enumerated() {
            let box = Rect(rect.x, rect.y + block.y - scroll, rect.width, block.height)
            if box.y + box.height >= rect.y, box.y < rect.y + rect.height {
                block.content.draw(
                    in: box, viewport: rect, id: namespace + ":media:\(index)", into: &list)
            }
        }
        for row in layout.rows {
            let y = rect.y + row.y - scroll
            guard y + row.size * layout.lineSpacing >= rect.y, y < rect.y + rect.height else {
                continue
            }
            let box = Rect(
                rect.x + row.x, y, row.width ?? max(0, rect.width - row.x - inset),
                row.size * layout.lineSpacing)
            let runs = row.runs ?? [StyledTextRun(row.text, row.ink)]
            // Only inline code backgrounds and links need glyph offsets here.
            // The Metal backend already owns text shaping/rasterization; plain
            // rows should not repeat that work on every scroll frame.
            let line =
                runs.contains { $0.style?.code == true || $0.style?.link != nil }
                ? CTLineCreateWithAttributedString(
                    TextTypography.attributed(runs, size: row.size, mono: row.code)) : nil
            var offset = 0
            for run in line == nil ? [] : runs {
                let start = offset
                let left = CTLineGetOffsetForStringIndex(line!, offset, nil)
                offset += run.text.utf16.count
                let right = CTLineGetOffsetForStringIndex(line!, offset, nil)
                let runBox = Rect(
                    box.x + min(left, right), box.y, max(0, abs(right - left)), box.height)
                if run.style?.code == true { list.commands.append(.rounded(runBox, 3, .raised)) }
                if let link = run.style?.link {
                    let hit = runBox.clipped(to: rect).clipped(
                        to: Rect(0, 0, list.width, list.height))
                    if hit.width > 0, hit.height >= min(12, row.size) {
                        let group = layout.linkMap[row.start + (row.offsets?[start] ?? start)]
                        let label = group.map { layout.links[$0].label } ?? run.text
                        var target = HitRegion(hit, .openLink, link, accessibilityLabel: label)
                        target.keyboardID = group.flatMap {
                            UIDocumentControls.identity(
                                namespace: namespace, kind: "link:" + link, index: $0)
                        }
                        list.hits.append(target)
                    }
                    list.fill(
                        Rect(runBox.x, runBox.y + row.size * 1.45, runBox.width, 0.7), .accent)
                }
            }
            list.commands.append(.styledText(box, runs, row.size, row.code))
            selections.append(
                SelectableLine(
                    rect: box, text: row.text, start: row.start, size: row.size, mono: row.code,
                    offsets: row.offsets, runs: runs))
        }
        list.textDocuments.append(
            SelectableDocument(
                text: layout.text, viewport: rect, lines: selections.sorted { $0.start < $1.start })
        )
    }
    public static func height(markdown: String, width: Double) -> Double {
        cache.layout(markdown, width: width).height
    }
    public static func wrap(_ text: String, width: Double, size: Double) -> [String] {
        MarkdownLayout.chunks(text, width: width, size: size, mono: false).map(\.text)
    }

}

/// Immutable layouts are shared by measurement, drawing and selection. Cache
/// keys exclude palette and scroll, and retained source bytes stay bounded.
final class MarkdownLayoutCache: @unchecked Sendable {
    private struct Key: Hashable {
        let source: String
        let width: Double
        let style: MarkdownLayout.Style
        var svgRevision: Int = SVGPresentation.shared.revision
    }
    private let capacity: Int
    init(capacity: Int = 8) { self.capacity = capacity }
    private let lock = NSLock()
    private var entries: [Key: MarkdownLayout] = [:]
    private var order: [Key] = []
    private var bytes = 0
    func cached(_ source: String, width: Double) -> MarkdownLayout? {
        lock.withLock { entries[Key(source: source, width: width, style: .document)] }
    }
    func layout(
        _ source: String, width: Double, cancellable: Bool = false,
        style: MarkdownLayout.Style = .document
    ) -> MarkdownLayout {
        let key = Key(source: source, width: width, style: style)
        if let existing = lock.withLock({ entries[key] }) { return existing }
        let prepared = MarkdownLayout(source, width: width, cancellable: cancellable, style: style),
            size = source.utf8.count
        guard !prepared.wasCancelled, !(cancellable && Task.isCancelled), size <= 8 * 1024 * 1024
        else { return prepared }
        lock.withLock {
            guard entries[key] == nil else { return }
            while !order.isEmpty && (order.count >= capacity || bytes + size > 8 * 1024 * 1024) {
                let old = order.removeFirst()
                entries.removeValue(forKey: old)
                bytes -= old.source.utf8.count
            }
            entries[key] = prepared
            order.append(key)
            bytes += size
        }
        return prepared
    }
}

public struct ChartRenderer {
    public init() {}
    public func draw(samples: [(String, Double)], in rect: Rect, into list: inout DisplayList) {
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        guard !samples.isEmpty else {
            UIContentState.draw(
                "No measurements yet", detail: "Measurements will appear here when available.",
                icon: .chart, in: rect, into: &list)
            return
        }
        let plot = Rect(rect.x + 48, rect.y + 50, max(0, rect.width - 70), max(0, rect.height - 90))
        let maximum = max(1, samples.map(\.1).max() ?? 1)
        for i in 0...4 {
            let y = plot.y + plot.height * Double(i) / 4
            list.commands.append(.line(plot.x, y, plot.x + plot.width, y, 1, .line))
            list.text(
                String(Int(maximum * (1 - Double(i) / 4))), rect.x + 4, y - 6, 40, size: 9,
                ink: .muted, mono: true)
        }
        let step = plot.width / Double(samples.count)
        for (i, sample) in samples.enumerated() {
            let h = plot.height * max(0, sample.1) / maximum
            list.fill(
                Rect(plot.x + Double(i) * step + 5, plot.y + plot.height - h, max(1, step - 10), h),
                .accent)
            list.text(
                sample.0, plot.x + Double(i) * step + 4, plot.y + plot.height + 8, step - 8,
                size: 9, ink: .muted)
        }
    }
}

public struct RendererRegistry: Sendable {
    private let activityState: ActivityViewState
    private let selectedChatPins: [String: String]
    public init(
        activityState: ActivityViewState = .init(), selectedChatPins: [String: String] = [:]
    ) {
        self.activityState = activityState
        self.selectedChatPins = selectedChatPins
    }
    public func draw(
        _ node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double,
        view: ResourceViewKind = .automatic, binary: BinaryDocument? = nil, bytes: Data? = nil,
        selection: Int? = nil, binaryError: String? = nil, previewError: String? = nil,
        previewLoading: Bool = false, owner: String? = nil,
        preparedDocuments: [String: MarkdownRenderer.Prepared] = [:],
        defersDocumentPreparation: Bool = false, at time: Double = 0, reduceMotion: Bool = false,
        lineNumbers: LineNumberMode = .absolute, activeSourceLine: Int? = nil, sourceSyntax: SourceSyntax? = nil,
        contentFocused: Bool = false, horizontalScroll: Double = 0,
        csvSelection: CSVSelection? = nil, csvColumnWidths: [Int: Double] = [:],
        csvResizeGuide: Double? = nil, csvOptions: CSVTableOptions = .init(),
        into list: inout DisplayList
    ) {
        let firstDocument = list.textDocuments.count
        defer {
            for index in firstDocument..<list.textDocuments.count
            where list.textDocuments[index].id.isEmpty {
                list.textDocuments[index].id =
                    node.id + ":" + view.rawValue + ":" + String(index - firstDocument)
            }
        }
        let kind = view == .automatic ? ResourceViewKind.preferred(for: node) : view
        if kind != .hex, previewLoading || (kind == .automatic && previewError == nil) {
            UIContentState.draw(
                "Opening resource…", detail: "Reading the file for a preview.", kind: .loading,
                in: rect, at: time, reduceMotion: reduceMotion, into: &list)
            return
        }
        if kind != .hex, let previewError {
            UIContentState.draw(
                "Couldn’t open resource", detail: previewError, kind: .failure, in: rect,
                action: owner.map { .init("Try again", .resourceRetry, value: $0) },
                focused: contentFocused, into: &list)
            return
        }
        if node.remoteFileSource != nil, kind == .image || kind == .hex {
            UIContentState.draw(
                "Preview unavailable",
                detail:
                    "Remote image and hex previews are not supported yet. Choose another view or resource.",
                in: rect, into: &list)
            return
        }
        if kind == .hex {
            if let binaryError {
                UIContentState.draw(
                    "Couldn’t open bytes", detail: binaryError, kind: .failure, in: rect,
                    action: owner.map { .init("Try again", .resourceRetry, value: $0) },
                    focused: contentFocused, into: &list)
            } else if let binary {
                HexRenderer().draw(
                    bytes ?? binary.bytes, totalBytes: binary.totalBytes, selection: selection,
                    in: rect, scroll: scroll, owner: owner.flatMap(PaneControlTarget.decode),
                    into: &list)
            } else {
                UIContentState.draw(
                    "Loading bytes…", detail: "Reading the file for a hex preview.", kind: .loading,
                    in: rect, at: time, reduceMotion: reduceMotion, into: &list)
            }
            return
        }
        if kind == .image, let path = node.filePath {
            list.commands.append(.clip(rect))
            defer { list.commands.append(.unclip) }
            var image = rect.inset(16)
            if URL(fileURLWithPath: path).pathExtension.lowercased() == "svg" {
                if let owner {
                    UIControls.button(
                        "View source", in: Rect(image.x, image.y, 112, 30), variant: .ghost,
                        action: .resourceText, value: owner, into: &list)
                    image = Rect(image.x, image.y + 36, image.width, max(0, image.height - 36))
                }
            }
            list.commands.append(.imagePreview(image, path, true))
            return
        }
        if kind == .chart {
            do {
                let plot = try UIChart.prepare(source: node.content.text)
                UIChart.draw(
                    plot, namespace: owner ?? node.id,
                    sourceAction: owner.map { .init("View source", .resourceText, value: $0) },
                    focused: contentFocused, in: rect, into: &list)
            } catch {
                UIContentState.draw(
                    "Couldn’t display chart", detail: error.localizedDescription, kind: .failure,
                    in: rect,
                    action: owner.map { .init("View source", .resourceText, value: $0) },
                    focused: contentFocused, into: &list)
            }
            return
        }
        if kind == .csv {
            guard case .textFile(_, let source) = node.content else {
                UIContentState.draw(
                    "CSV preview needs a text file", detail: "Open a readable CSV file to view its table.",
                    in: rect, into: &list)
                return
            }
            CSVPreview.draw(
                source, partial: node.textPreviewTruncated == true, id: node.id, owner: owner,
                focused: contentFocused, in: rect, scroll: scroll, horizontalScroll: horizontalScroll,
                selection: csvSelection, widths: csvColumnWidths, resizeGuide: csvResizeGuide,
                options: csvOptions,
                into: &list)
            return
        }
        if kind == .markdown, node.remoteFileSource == nil, let path = node.filePath,
            let media = MediaContent(source: path), media.kind == .audio || media.kind == .video
        {
            media.draw(
                in: Rect(
                    rect.x, rect.y + 16, rect.width,
                    min(max(0, rect.height - 16), media.height(width: rect.width))), viewport: rect,
                id: node.id,
                audioResourceID: media.kind == .audio ? node.id : nil, into: &list)
            return
        }
        if kind == .text {
            if node.actionCall != nil || node.actionResult != nil {
                UISourcePreview.draw(
                    ActionPresentation.raw(node), path: "action.json", in: rect, scroll: scroll, lineNumbers: lineNumbers,
                    activeLine: activeSourceLine, into: &list)
            } else {
                UISourcePreview.draw(
                    node.content.text, path: node.filePath, in: rect, scroll: scroll,
                    truncated: node.textPreviewTruncated == true
                        || (node.remoteFileSource != nil
                            && node.output == "Remote file preview truncated."),
                    lineNumbers: lineNumbers, activeLine: activeSourceLine, syntax: sourceSyntax, into: &list)
            }
            return
        }
        if kind == .markdown, node.actionCall == nil, node.actionResult == nil, node.task == nil {
            switch node.content {
            case .note, .textFile:
                UIDocumentPreview.draw(
                    node.content.text, resourceID: node.id,
                    partial: node.textPreviewTruncated == true
                        || (node.remoteFileSource != nil
                            && node.output == "Remote file preview truncated."),
                    owner: node.remoteFileSource == nil
                        ? owner.flatMap(PaneControlTarget.decode) : nil, focused: contentFocused,
                    prepared: preparedDocuments[owner ?? node.id],
                    defersPreparation: defersDocumentPreparation, preparationID: owner ?? node.id,
                    at: time, reduceMotion: reduceMotion, in: rect, scroll: scroll, into: &list)
                return
            default: break
            }
        }
        drawNatural(
            node, snapshot: snapshot, in: rect, scroll: scroll,
            owner: owner.flatMap(PaneControlTarget.decode), focused: contentFocused,
            lineNumbers: lineNumbers, sourceSyntax: sourceSyntax, into: &list)
    }
    private func drawNatural(
        _ node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double,
        owner: PaneControlTarget?, focused: Bool, lineNumbers: LineNumberMode,
        sourceSyntax: SourceSyntax?, into list: inout DisplayList
    ) {
        if node.task != nil {
            AgentTubeInspector.drawTask(
                node, snapshot: snapshot, in: rect, scroll: scroll, into: &list)
            return
        }
        if node.actionCall != nil || node.actionResult != nil {
            ActionRenderer().draw(
                node: node, snapshot: snapshot, in: rect, scroll: scroll, into: &list)
            return
        }
        switch node.content {
        case .process(let command):
            if node.execution?.isSession == true, !snapshot.children(of: node.id).isEmpty {
                Notebook(root: node, snapshot: snapshot, activityState: activityState).draw(
                    snapshot: snapshot, in: rect, scroll: scroll, owner: owner, sessionKind: .shell,
                    focused: focused, selectedPinID: selectedChatPins[owner?.paneID ?? node.id],
                    into: &list)
            } else if node.execution?.isSession == true, node.output.isEmpty {
                UISessionState.draw(.shell, in: rect, owner: owner, focused: focused, into: &list)
            } else {
                let output = TerminalText.snapshot(
                    node.output, columns: node.terminalSize?.columns ?? 100)
                let text =
                    node.execution?.isSession == true
                    ? output : "$ " + command + (output.isEmpty ? "" : "\n" + output)
                SourceTextRenderer().draw(
                    layout: SourceTextLayout(text, compact: true), path: nil, in: rect,
                    scroll: scroll, lineNumbers: false, into: &list)
                if node.status == .running {
                    if list.terminalViewports == nil { list.terminalViewports = [] }
                    list.terminalViewports?.append(TerminalViewport(node.id, in: rect, priority: 3))
                }
            }
        case .artifact(let path):
            if node.remoteFileSource != nil {
                list.text(
                    node.output.isEmpty ? "Loading remote file…" : node.output, rect.x + 18,
                    rect.y + 18, rect.width - 36, ink: .muted)
                return
            }
            if let media = MediaContent(source: path), media.kind == .audio || media.kind == .video
            {
                media.draw(
                    in: Rect(
                        rect.x, rect.y + 16, rect.width,
                        min(max(0, rect.height - 16), media.height(width: rect.width))),
                    viewport: rect, id: node.id,
                    audioResourceID: media.kind == .audio ? node.id : nil, into: &list)
            } else {
                list.commands.append(.clip(rect))
                list.commands.append(.imagePreview(rect.inset(16), path, true))
                list.commands.append(.unclip)
            }
        case .textFile(let path, let body):
            if path.hasSuffix(".md") {
                MarkdownRenderer().draw(markdown: body, in: rect, scroll: scroll, into: &list)
            } else {
                UISourcePreview.draw(
                    body, path: path, in: rect, scroll: scroll,
                    truncated: node.textPreviewTruncated == true
                        || (node.remoteFileSource != nil
                            && node.output == "Remote file preview truncated."),
                    lineNumbers: lineNumbers, syntax: sourceSyntax, into: &list)
            }
        case .message:
            ConversationRenderer(activityState: activityState, selectedChatPins: selectedChatPins)
                .draw(
                    node: node, snapshot: snapshot, in: rect, scroll: scroll, includeRoot: true,
                    owner: owner, focused: focused, into: &list)
        case .note:
            MarkdownRenderer().draw(
                node: node, snapshot: snapshot, in: rect, scroll: scroll, into: &list)
        case .conversation, .agent:
            ConversationRenderer(activityState: activityState, selectedChatPins: selectedChatPins)
                .draw(
                    node: node, snapshot: snapshot, in: rect, scroll: scroll, includeRoot: false,
                    owner: owner, focused: focused, into: &list)
        case .workspace, .project, .directory, .folder, .machine:
            // Containers are navigation, not documents. This also covers restored
            // preview tabs and explicit opens, not only tree selection.
            break
        }
    }
}

public struct ConversationRenderer: ContentRenderer {
    private let activityState: ActivityViewState
    private let selectedChatPins: [String: String]
    public init(
        activityState: ActivityViewState = .init(), selectedChatPins: [String: String] = [:]
    ) {
        self.activityState = activityState
        self.selectedChatPins = selectedChatPins
    }
    public func draw(
        node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double,
        into list: inout DisplayList
    ) {
        draw(
            node: node, snapshot: snapshot, in: rect, scroll: scroll, includeRoot: false,
            into: &list)
    }
    public func draw(
        node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double,
        includeRoot: Bool, owner: PaneControlTarget? = nil, focused: Bool = false,
        into list: inout DisplayList
    ) {
        Notebook(
            root: node, snapshot: snapshot, includeRoot: includeRoot, activityState: activityState
        ).draw(
            snapshot: snapshot, in: rect, scroll: scroll, owner: owner, focused: focused,
            selectedPinID: selectedChatPins[owner?.paneID ?? node.id], into: &list)
    }
}
