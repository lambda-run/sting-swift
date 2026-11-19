import OneShotUI
import Foundation
import StingProtocol
import CoreText

/// One ordered session, projected from the resource graph. Shell containers keep
/// execution alive; command cells show their individual results exactly once.
public struct Notebook: Sendable {
    public static func supports(_ node: ResourceNode, index: WorkspaceIndex) -> Bool {
        guard node.task == nil, node.actionCall == nil, node.actionResult == nil else {
            return false
        }
        switch node.content {
        case .message, .conversation, .agent: return true
        case .process:
            return node.execution?.isSession == true && !index.children(of: node.id).isEmpty
        default: return false
        }
    }
    private static let markdownCache = MarkdownLayoutCache(capacity: 128)
    private static let cellSpacing = 4.0
    private static let audioExtensions: Set<String> = ["caf", "wav", "aiff", "aif", "m4a", "mp3"]
    public static let emptyResponse =
        "No reply was returned. Your request was saved; try sending it again."
    public enum Cell: Sendable {
        case markdown(ResourceNode, String)
        case command(ResourceNode, SourceTextLayout)
        case action(ResourceNode, ActionPresentation)
        case audio(ResourceNode, resourceID: String)
        case media(ResourceNode, MediaContent)
        case activity(ResourceNode, ActivityPresentation)
        public var node: ResourceNode {
            switch self {
            case .markdown(let node, _), .command(let node, _), .action(let node, _),
                .audio(let node, _), .media(let node, _), .activity(let node, _):
                node
            }
        }
        var headerHeight: Double {
            guard case .markdown = self else { return 0 }
            if node.participant != nil { return 26 }
            if case .message(let role, _) = node.content {
                if role == .user { return 0 }
                if role == .assistant {
                    return ResponseStatus(node).phase == .complete ? 0 : UIResponseStatus.height
                }
                return 18
            }
            return 0
        }
        var markdownStyle: MarkdownLayout.Style {
            if node.participant == nil, case .message(.user, _) = node.content { return .prompt }
            return .transcript
        }
        var textPrefix: String { headerHeight > 0 ? headerLabel + "\n" : "" }
        var headerLabel: String {
            if let participant = node.participant { return participant.label }
            guard case .message(let role, _) = node.content else { return "" }
            return role == .assistant
                ? ResponseStatus(node).label : (role == .user ? "You" : role.title)
        }
        var footerHeight: Double {
            if node.participant != nil { return 0 }
            if case .message(.assistant, _) = node.content, ResponseStatus(node).needsRecovery {
                return UIResponseStatus.recoveryHeight
            }
            return 0
        }
        func height(width: Double) -> Double {
            switch self {
            case .markdown(_, let text):
                Notebook.markdownCache.layout(text, width: width, style: markdownStyle).height
                    + headerHeight + footerHeight
            case .command(_, let layout): layout.height
            case .action(_, let value): ActionRenderer().height(value, width: width - 24) + 24
            case .audio(let node, _): node.meetingSource != nil ? 62 : 108
            case .media(_, let media): media.height(width: width)
            case .activity(_, let activity):
                activity.height(width: width, state: ActivityViewState())
            }
        }
        func selectableText(width: Double) -> String {
            switch self {
            case .markdown(_, let text):
                return textPrefix
                    + Notebook.markdownCache.layout(text, width: width, style: markdownStyle).text
            case .command(_, let layout): return layout.text
            case .action(_, let value):
                // ActionRenderer's text body uses this narrower card viewport.
                guard !value.text.isEmpty else { return "" }
                return value.code
                    ? SourceTextLayout(value.text).text
                    : MarkdownRenderer.selectableText(markdown: value.text, width: width - 32)
            case .audio: return ""
            case .media(_, let media): return media.title + "\n"
            case .activity: return ""
            }
        }
    }
    public let cells: [Cell]
    public let pinnedNodes: [ResourceNode]
    public let rootID: String
    private let displayCells: [Cell]
    private let activityState: ActivityViewState
    private var measuredWidth: Double?
    private var measuredHeights: [Double] = []
    private var markdownLayouts: [Int: MarkdownLayout] = [:]
    var usesSVGPresentation: Bool {
        markdownLayouts.values.contains { !$0.svgBlocks.isEmpty }
    }
    private var cellWidths: [Double] = []
    private var selectionTexts: [String] = []
    private var selectionText: String?
    private var numbered = false
    public private(set) var navigationLines: [TranscriptLine] = []
    public static let lineNumberGutter = 48.0
    public init(
        root: ResourceNode, snapshot: WorkspaceSnapshot, includeRoot: Bool = false,
        index suppliedIndex: WorkspaceIndex? = nil, previous: Notebook? = nil,
        activityState: ActivityViewState = .init()
    ) {
        let index = suppliedIndex ?? WorkspaceIndex(snapshot)
        self.init(
            records: Self.records(
                root: root, index: index, includeRoot: includeRoot, snapshot: snapshot),
            rootID: root.id, snapshot: snapshot, previous: previous, activityState: activityState)
    }
    static func records(
        root: ResourceNode, index: WorkspaceIndex, includeRoot: Bool, snapshot: WorkspaceSnapshot
    ) -> [ResourceNode] {
        var pending = includeRoot ? [root] : index.children(of: root.id)
        var visited = Set<String>(), records: [ResourceNode] = []
        while let node = pending.popLast() {
            guard visited.insert(node.id).inserted else { continue }
            if node.id != root.id && node.content.kind == .agent { continue }
            pending.append(contentsOf: index.children(of: node.id))
            if node.content.kind == .message || node.content.kind == .note
                || (node.content.kind == .process && node.execution?.isSession != true)
            {
                records.append(node)
            }
        }
        // Timestamp order interleaves shell and model events; structural tree order
        // would put every command before every reply merely because it owns a shell.
        // The wire date format rounds to seconds. Equal timestamps must retain
        // insertion order (user, then reply), never random UUID ordering.
        let positions = Dictionary(
            uniqueKeysWithValues: snapshot.nodes.enumerated().map { ($0.element.id, $0.offset) })
        records.sort { a, b in
            a.createdAt == b.createdAt
                ? positions[a.id, default: 0] < positions[b.id, default: 0]
                : a.createdAt < b.createdAt
        }
        if root.meetingSource != nil { return records }
        let recent = Set(records.suffix(1000).map(\.id))
        return records.filter { recent.contains($0.id) || $0.chatPin?.isPinned == true }
    }
    init(
        records: [ResourceNode], rootID: String, snapshot: WorkspaceSnapshot, previous: Notebook?,
        activityState: ActivityViewState = .init()
    ) {
        self.rootID = rootID
        pinnedNodes = records.filter { $0.chatPin?.isPinned == true && ChatPin.supports($0) }.sorted
        {
            if ($0.chatPin?.source == .user) != ($1.chatPin?.source == .user) {
                return $0.chatPin?.source == .user
            }
            return $0.chatPin!.date > $1.chatPin!.date
        }
        self.activityState = activityState
        let previousCells = Dictionary(
            uniqueKeysWithValues: (previous?.cells ?? []).map { ($0.node.id, $0) })
        let resources = Dictionary(uniqueKeysWithValues: snapshot.nodes.map { ($0.id, $0) })
        cells = records.flatMap { node -> [Cell] in
            let cell: Cell
            if node.actionCall != nil || node.actionResult != nil {
                cell = .action(node, ActionPresentation(node: node, snapshot: snapshot))
            } else if case .process(let command) = node.content {
                if case .command(let old, let layout) = previousCells[node.id],
                    old.content == node.content, old.output == node.output,
                    old.terminalSize == node.terminalSize
                {
                    cell = .command(node, layout)
                } else {
                    let output = TerminalText.snapshot(
                        node.output, columns: node.terminalSize?.columns ?? 100)
                    cell = .command(
                        node,
                        SourceTextLayout(
                            "$ " + command + (output.isEmpty ? "" : "\n" + output), compact: true))
                }
            } else if case .message(_, let body) = node.content {
                let pending = Self.messageText(node, body: body)
                let output = ModelFailurePresentation.output(for: node)
                cell = .markdown(
                    node, pending + (output.isEmpty ? "" : (pending.isEmpty ? "" : "\n\n") + output)
                )
            } else {
                cell = .markdown(node, node.content.text)
            }
            guard case .message = node.content else { return [cell] }
            var seen = Set<String>()
            let inlineSources = Set(
                node.content.text.components(separatedBy: "\n").compactMap {
                    MarkdownLayout.mediaContent($0)?.source
                })
            let children = snapshot.children(of: node.id)
            let imageReferences = children.compactMap { child -> String? in
                guard
                    [BuiltinAction.resourceRead.rawValue, BuiltinAction.uiOpen.rawValue].contains(
                        child.actionCall?.name ?? ""),
                    let result = child.actionResult, !result.isError,
                    let id = child.actionCall?.arguments[ActionField.resourceID.rawValue]?.string,
                    let target = resources[id], target.remoteFileSource == nil,
                    let path = target.filePath, MediaContent(source: path)?.kind == .image
                else { return nil }
                return id
            }
            let references =
                (node.contextIDs ?? []) + children.filter { $0.content.kind == .artifact }.map(\.id)
                + imageReferences
            let recordings = references.compactMap { id -> Cell? in
                guard seen.insert(id).inserted, var attachment = resources[id],
                    let path = attachment.filePath,
                    attachment.remoteFileSource == nil,
                    let media = MediaContent(source: path, title: attachment.title),
                    !inlineSources.contains(media.source)
                else { return nil }
                // The same recording can be referenced in several messages; cell identity is per attachment.
                attachment.id = node.id + ":attachment:" + id
                attachment.parentID = node.id
                if Self.audioExtensions.contains(
                    URL(fileURLWithPath: path).pathExtension.lowercased())
                {
                    return .audio(attachment, resourceID: id)
                }
                return .media(attachment, media)
            }
            return [cell] + recordings
        }
        // A command owned by a tool already appears in that tool's details.
        let linked = Set(
            records.compactMap { node -> String? in
                guard case .object(let fields) = node.actionResult?.content else { return nil }
                return fields[ActionField.operationID.rawValue]?.string
            })
        var projected: [Cell] = [], pending: [ResourceNode] = []
        func flush() {
            guard let first = pending.first else { return }
            projected.append(
                .activity(first, ActivityPresentation(nodes: pending, snapshot: snapshot)))
            pending.removeAll()
        }
        for cell in cells {
            switch cell {
            case .action: pending.append(cell.node)
            case .command:
                // Tool-owned output stays in its action disclosure. Commands
                // entered directly are transcript cells, never tool activity.
                if !linked.contains(cell.node.id) {
                    flush()
                    projected.append(cell)
                }
            case .markdown(let node, let text)
            where node.status == .complete && text.isEmpty
                && node.modelTurns?.contains(where: { !$0.toolCalls.isEmpty }) == true:
                break
            default:
                flush()
                projected.append(cell)
            }
        }
        flush()
        displayCells = projected
    }
    private func contentWidth(_ cell: Cell, available: Double) -> Double {
        switch cell {
        case .media, .audio: return min(560, available)
        default: return available
        }
    }
    private func spacing(after index: Int) -> Double {
        let cells = displayCells
        guard index + 1 < cells.count else { return 0 }
        if cells[index + 1].node.participant != nil { return 14 }
        if case .message(.user, _) = cells[index + 1].node.content { return 10 }
        return Self.cellSpacing
    }
    func measured(width: Double, lineNumbers: Bool = false) -> Notebook {
        let cells = displayCells
        let width = ChatMessageLayout.availableWidth(max(0, width - (lineNumbers ? Self.lineNumberGutter : 0)))
        var copy = self
        copy.numbered = lineNumbers
        copy.measuredWidth = width
        copy.cellWidths = cells.map { contentWidth($0, available: width) }
        copy.markdownLayouts = Dictionary(
            uniqueKeysWithValues: cells.enumerated().compactMap { index, cell in
                if case .markdown(_, let text) = cell {
                    return (
                        index,
                        Self.markdownCache.layout(
                            text, width: copy.cellWidths[index], style: cell.markdownStyle)
                    )
                }
                return nil
            })
        copy.measuredHeights = cells.enumerated().map { index, cell in
            if let layout = copy.markdownLayouts[index] {
                return layout.height + cell.headerHeight + cell.footerHeight
            }
            return cellHeight(cell, width: copy.cellWidths[index])
        }
        copy.selectionTexts = cells.enumerated().map { index, cell in
            if let layout = copy.markdownLayouts[index] {
                return cell.textPrefix + layout.text
            }
            return cellText(cell, width: copy.cellWidths[index])
        }
        copy.selectionText = copy.selectionTexts.joined(separator: "\n")
        var lines: [TranscriptLine] = [], y = 0.0
        for (index, cell) in cells.enumerated() {
            let height = copy.measuredHeights[index]
            if cell.headerHeight > 0 {
                lines.append(.init(y: y + 5, height: min(20, max(1, cell.headerHeight - 5)), text: cell.headerLabel))
            }
            if let layout = copy.markdownLayouts[index] {
                lines += layout.navigationLines.map {
                    var line = $0
                    line.y += y + cell.headerHeight
                    return line
                }
                lines += layout.media.map { .init(y: y + cell.headerHeight + $0.y, height: $0.height) }
                lines += layout.svgBlocks.map { .init(y: y + cell.headerHeight + $0.y, height: $0.height) }
            } else if case .command(_, let source) = cell {
                lines += source.lines.enumerated().map { row, text in
                    .init(y: y + 12 + Double(row) * 20, height: 20, text: text, x: 16, size: 12, mono: true)
                }
            } else if case .activity(_, let activity) = cell {
                lines.append(.init(y: y + 8, height: 20, text: activity.summary, x: 26, size: 12))
            } else {
                lines.append(.init(y: y, height: height))
            }
            y += height + spacing(after: index)
        }
        copy.navigationLines = lines.sorted { $0.y < $1.y }
        return copy
    }
    private func cellHeight(_ cell: Cell, width: Double) -> Double {
        if case .activity(_, let activity) = cell {
            return activity.height(width: width, state: activityState)
        }
        return cell.height(width: width)
    }
    private func cellText(_ cell: Cell, width: Double) -> String {
        if case .activity(_, let activity) = cell {
            return activity.selectableText(width: width, state: activityState)
        }
        return cell.selectableText(width: width)
    }
    public func height(width: Double) -> Double {
        let cells = displayCells
        let width = ChatMessageLayout.availableWidth(max(0, width - (numbered ? Self.lineNumberGutter : 0)))
        let content =
            measuredWidth == width
            ? measuredHeights.reduce(0, +)
            : cells.reduce(0) { $0 + cellHeight($1, width: contentWidth($1, available: width)) }
        return content + cells.indices.reduce(0) { $0 + spacing(after: $1) }
    }
    public func scrollOffset(_ proposed: Double, in viewport: Rect) -> Double {
        guard proposed.isFinite else { return 0 }
        return min(
            max(0, proposed),
            max(
                0,
                height(width: viewport.width)
                    - max(
                        0,
                        viewport.height
                            - ChatPinLayout.height(in: viewport, hasPins: !pinnedNodes.isEmpty))))
    }
    private static func messageText(_ node: ResourceNode, body: String) -> String {
        guard body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            case .message(.assistant, _) = node.content
        else { return body }
        if node.status == .running { return "" }
        if node.status == .failed {
            return ModelFailurePresentation.output(for: node).isEmpty
                ? "The response couldn’t be completed. Your request is saved." : body
        }
        if node.status == .cancelled {
            return "Response stopped. Your request and any partial response are saved."
        }
        if node.status == .offline { return "The assistant is offline. Your request is saved." }
        if node.status == .idle, ModelFailurePresentation.output(for: node).isEmpty {
            return "Waiting to start…"
        }
        // Completed tool-only turns are represented by their action cards.
        if node.modelTurns?.contains(where: { !$0.toolCalls.isEmpty }) == true { return body }
        if !node.output.isEmpty { return body }
        return emptyResponse
    }
    public func draw(
        snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double, playingAudioID: String? = nil,
        owner: PaneControlTarget? = nil, sessionKind: UISessionState.Kind = .conversation,
        focused: Bool = false, selectedPinID: String? = nil,
        lineNumbers: LineNumberMode = .off, cursor: TranscriptCursor? = nil,
        into list: inout DisplayList
    ) {
        if numbered != (lineNumbers != .off) || measuredWidth == nil {
            measured(width: rect.width, lineNumbers: lineNumbers != .off).draw(
                snapshot: snapshot, in: rect, scroll: scroll, playingAudioID: playingAudioID,
                owner: owner, sessionKind: sessionKind, focused: focused, selectedPinID: selectedPinID,
                lineNumbers: lineNumbers, cursor: cursor, into: &list)
            return
        }
        let cells = displayCells
        if cells.isEmpty {
            UISessionState.draw(sessionKind, in: rect, owner: owner, focused: focused, into: &list)
            return
        }
        let offset = scrollOffset(scroll, in: rect)
        let transcriptViewport = ChatPinLayout.draw(
            pinnedNodes, snapshot: snapshot, selectedID: selectedPinID,
            owner: owner?.paneID ?? rootID, in: rect, into: &list)
        let numberWidth = lineNumbers == .off ? 0 : Self.lineNumberGutter
        let gutter = ChatMessageLayout.gutter(width: max(0, transcriptViewport.width - numberWidth))
        let rect = Rect(
            transcriptViewport.x + numberWidth + gutter, transcriptViewport.y,
            ChatMessageLayout.availableWidth(max(0, transcriptViewport.width - numberWidth)), transcriptViewport.height)
        let active = cursor?.rootID == rootID
            ? min(max(0, cursor?.row ?? 0), max(0, navigationLines.count - 1))
            : (navigationLines.firstIndex { $0.y + $0.height > offset } ?? 0)
        list.commands.append(.clip(transcriptViewport))
        for (index, line) in navigationLines.enumerated() {
            let y = rect.y + line.y - offset
            guard y + line.height > rect.y, y < rect.y + rect.height else { continue }
            if lineNumbers != .off {
                let target = Rect(transcriptViewport.x, y, numberWidth - 6, min(24, line.height))
                list.commands.append(.rightText(target, lineNumbers.label(row: index, active: active), 11,
                                                index == active ? .accent : .muted, true))
                if let owner {
                    list.hits.append(HitRegion(target.clipped(to: transcriptViewport), .transcriptLine,
                        PaneControlTarget(owner.paneID, String(index)).encoded,
                        accessibilityLabel: "Go to line \(index + 1)"))
                }
            }
            if index == active, cursor?.rootID == rootID {
                list.fill(Rect(rect.x, y, rect.width, min(line.height, 24)), .selected.opacity(0.4))
                let prefix = String(line.text.prefix(cursor?.column ?? 0))
                let font = line.mono ? CTFontCreateWithName("Menlo" as CFString, line.size, nil)
                    : CTFontCreateUIFontForLanguage(.system, line.size, nil)!
                let run = CTLineCreateWithAttributedString(NSAttributedString(string: prefix,
                    attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
                let x = rect.x + line.x + CTLineGetTypographicBounds(run, nil, nil, nil)
                list.fill(Rect(min(rect.x + rect.width - 2, x), y, 2, min(line.height, 20)), .accent)
            }
        }
        list.commands.append(.unclip)
        var y = rect.y - offset
        let widths =
            measuredWidth == rect.width
            ? cellWidths : cells.map { contentWidth($0, available: rect.width) }
        let texts =
            measuredWidth == rect.width
            ? selectionTexts
            : cells.enumerated().map { cellText($0.element, width: widths[$0.offset]) }
        let fullText =
            measuredWidth == rect.width ? selectionText ?? "" : texts.joined(separator: "\n")
        var transcript = SelectableDocument(text: fullText, viewport: transcriptViewport, lines: [])
        transcript.id = "transcript:" + rootID
        transcript.preservesSelectionOnUpdate = true
        var textOffset = 0
        let firstHit = list.hits.count
        list.commands.append(.clip(rect))
        defer {
            list.commands.append(.unclip)
            for i in firstHit..<list.hits.count {
                list.hits[i].rect = list.hits[i].rect.clipped(to: rect)
            }
        }
        for (index, cell) in cells.enumerated() {
            let width = widths[index], x = rect.x
            let height =
                measuredWidth == rect.width
                ? measuredHeights[index] : cellHeight(cell, width: width)
            defer {
                y += height + spacing(after: index)
                textOffset += texts[index].utf16.count + 1
            }
            guard y + height >= rect.y, y < rect.y + rect.height else { continue }
            let viewport = Rect(x, y, width, height), visible = viewport.clipped(to: rect),
                firstDocument = list.textDocuments.count
            if case .activity = cell {
            } else {
                MessageRunDetails.registerContext(cell.node, owner: owner,
                    in: Rect(x, y, rect.width, height), viewport: rect, into: &list)
            }
            switch cell {
            case .markdown(let node, let text):
                let layout =
                    measuredWidth == rect.width
                    ? markdownLayouts[index]
                        ?? Self.markdownCache.layout(text, width: width, style: cell.markdownStyle)
                    : Self.markdownCache.layout(text, width: width, style: cell.markdownStyle)
                if case .message(let role, _) = node.content {
                    let label = cell.headerLabel
                    if cell.headerHeight > 0 {
                        let labelRect: Rect
                        if role == .assistant, node.participant == nil {
                            let status = ResponseStatus(node),
                                header = Rect(x, y, width, cell.headerHeight)
                            UIResponseStatus.draw(status, in: header, viewport: rect, into: &list)
                            labelRect = UIResponseStatus.labelRect(status, in: header)
                        } else {
                            labelRect = Rect(x + 18, y + 5, max(0, width - (node.participant == nil ? 36 : 90)), 16)
                            list.text(label, x + 18, y + 5, labelRect.width,
                                      size: node.participant == nil ? 10 : 11, ink: .muted)
                            if node.participant != nil {
                                var rename = HitRegion(labelRect.clipped(to: rect), .meetingRenameSpeaker, node.id)
                                rename.accessibilityLabel = "Rename " + label
                                rename.keyboardID = "meeting.speaker." + node.id
                                list.hits.append(rename)
                            }
                        }
                        let visibleLabel = labelRect.clipped(to: rect)
                        if visibleLabel.width > 0, visibleLabel.height > 0 {
                            transcript.lines.append(
                                SelectableLine(
                                    rect: labelRect, text: label, start: textOffset, size: 10,
                                    mono: false))
                        }
                    }
                    let
                        body = Rect(
                            x, y + cell.headerHeight, width,
                            height - cell.headerHeight - cell.footerHeight),
                        clipped = body.clipped(to: rect)
                    MarkdownRenderer().draw(
                        layout: layout, in: clipped, scroll: clipped.y - body.y, namespace: node.id,
                        into: &list)
                    if cell.footerHeight > 0 {
                        UIResponseStatus.recovery(
                            in: Rect(
                                x, y + height - cell.footerHeight, rect.width, cell.footerHeight),
                            viewport: rect,
                            target: owner.map { PaneControlTarget($0.paneID, node.id) }, into: &list
                        )
                    }
                } else {
                    MarkdownRenderer().draw(
                        layout: layout, in: visible, scroll: visible.y - y, namespace: node.id,
                        into: &list)
                }
            case .command(let node, let layout):
                SourceTextRenderer().draw(
                    layout: layout, path: nil, in: visible, scroll: visible.y - y,
                    lineNumbers: false, into: &list)
                if node.status == .running, visible.height > 0 {
                    if list.terminalViewports == nil { list.terminalViewports = [] }
                    list.terminalViewports?.append(
                        TerminalViewport(
                            node.id, in: Rect(x, rect.y, width, rect.height), priority: 1))
                }
            case .action(let node, _):
                ActionRenderer().draw(
                    node: node, snapshot: snapshot, in: visible, scroll: visible.y - y, into: &list)
            case .activity(_, let activity):
                activity.draw(in: viewport, viewport: rect, state: activityState, into: &list)
            case .audio(let node, let resourceID):
                if let media = MediaContent(
                    source: node.filePath ?? "", title: node.title, kind: .audio)
                {
                    media.draw(
                        in: viewport, viewport: rect, id: node.id, audioResourceID: resourceID,
                        compactAudio: node.meetingSource != nil, into: &list)
                }
            case .media(let node, let media):
                media.draw(in: viewport, viewport: rect, id: node.id, into: &list)
            }
            for i in firstDocument..<list.textDocuments.count {
                let roleOffset: Int
                if case .markdown = cell {
                    roleOffset = cell.textPrefix.utf16.count
                } else {
                    roleOffset = 0
                }
                for var line in list.textDocuments[i].lines {
                    line.start += textOffset + roleOffset
                    transcript.lines.append(line)
                }
            }
            list.textDocuments.removeSubrange(firstDocument...)
        }
        if !transcript.text.isEmpty { list.textDocuments.append(transcript) }
    }
}
