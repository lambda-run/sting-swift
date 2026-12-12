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
    private static let verticalInset = UISpacing.sm.points
    private static let audioExtensions: Set<String> = ["caf", "wav", "aiff", "aif", "m4a", "mp3"]
    public static let emptyResponse =
        "No reply was returned. Your request was saved; try sending it again."
    public enum Cell: Sendable {
        case markdown(ResourceNode, String, round: Int? = nil)
        case thinking(ResourceNode, expanded: Bool, round: Int? = nil)
        case command(ResourceNode, SourceTextLayout)
        case action(ResourceNode, ActionPresentation)
        case csv(ResourceNode, resourceID: String, expanded: Bool)
        case audio(ResourceNode, resourceID: String)
        case media(ResourceNode, MediaContent, resourceID: String)
        case activity(ResourceNode, ActivityPresentation)
        public var node: ResourceNode {
            switch self {
            case .markdown(let node, _, _), .thinking(let node, _, _), .command(let node, _), .action(let node, _),
                .csv(let node, _, _), .audio(let node, _), .media(let node, _, _), .activity(let node, _):
                node
            }
        }
        var attachmentID: String? {
            switch self {
            case .csv(_, let id, _), .audio(_, let id), .media(_, _, let id): id
            default: nil
            }
        }
        var headerHeight: Double {
            if case .thinking = self { return UIResponseStatus.height }
            guard case .markdown = self else { return 0 }
            if node.participant != nil { return 30 }
            if case .message(let role, _) = node.content {
                if role == .user { return 0 }
                if role == .assistant {
                    if node.thinkingSummary != nil && ResponseStatus(node).phase == .thinking { return 0 }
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
            if case .thinking = self { return Self.liveThinking(node) ? "Assistant · Thinking" : "Thinking summary" }
            if let participant = node.participant { return participant.label }
            guard case .message(let role, _) = node.content else { return "" }
            return role == .assistant
                ? ResponseStatus(node).label : (role == .user ? "You" : role.title)
        }
        var footerHeight: Double {
            if case .thinking = self { return 0 }
            if node.participant != nil { return 0 }
            if case .message(.assistant, _) = node.content, ResponseStatus(node).needsRecovery {
                return UIResponseStatus.recoveryHeight
            }
            if MessageRunSummary.supports(node), node.modelReplySeconds != nil || node.connectionUsage?.isEmpty == false {
                return 18
            }
            return 0
        }
        func height(width: Double) -> Double {
            switch self {
            case .thinking(let node, let expanded, _):
                headerHeight + (expanded ? Notebook.markdownCache.layout(node.thinkingSummary?.text ?? "",
                    width: width, style: .transcript).height : 0)
            case .markdown(_, let text, _):
                Notebook.markdownCache.layout(text, width: width, style: markdownStyle).height
                    + headerHeight + footerHeight
            case .command(_, let layout): layout.height
            case .action(_, let value): ActionRenderer().height(value, width: width - 24) + 24
            case .csv(_, _, let expanded): expanded ? 284 : 32
            case .audio(let node, _): node.meetingSource != nil ? 62 : 108
            case .media(_, let media, _): media.height(width: width)
            case .activity(_, let activity):
                activity.height(width: width, state: ActivityViewState())
            }
        }
        func selectableText(width: Double) -> String {
            switch self {
            case .thinking(let node, let expanded, _):
                return expanded ? textPrefix + Notebook.markdownCache.layout(node.thinkingSummary?.text ?? "",
                    width: width, style: .transcript).text : headerLabel
            case .markdown(_, let text, _):
                return textPrefix
                    + Notebook.markdownCache.layout(text, width: width, style: markdownStyle).text
            case .command(_, let layout): return layout.text
            case .action(_, let value):
                // ActionRenderer's text body uses this narrower card viewport.
                guard !value.text.isEmpty else { return "" }
                return value.code
                    ? SourceTextLayout(value.text).text
                    : MarkdownRenderer.selectableText(markdown: value.text, width: width - 32)
            case .csv(let attachment, _, _): return attachment.title
            case .audio: return ""
            case .media(_, let media, _): return media.title + "\n"
            case .activity: return ""
            }
        }
        static func liveThinking(_ node: ResourceNode) -> Bool {
            node.status == .running && node.thinkingSummary?.isStreaming == true
        }
        static func thinkingID(_ node: ResourceNode, round: Int? = nil) -> String {
            let id = "thinking:" + node.id + (round.map { ":round:\($0)" } ?? "")
            return id + (liveThinking(node) ? ":live" : ":finished")
        }
    }
    public let cells: [Cell]
    public let csvAttachments: [String: ResourceNode]
    public let pinnedNodes: [ResourceNode]
    public let rootID: String
    public let meetingSource: MeetingSource?
    public let meetingRecording: MeetingPlaybackRecording?
    public private(set) var meetingTurns: [MeetingPlaybackTurn] = []
    private var meetingTurnEnds: [Double] = []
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
    public static let lineNumberGutter = UISpacing.xxl.points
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
            if node.id != root.id {
                if node.content.kind == .agent { continue }
                if root.content == .conversation && node.content == .conversation { continue }
            }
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
        self.activityState = activityState
        let previousCells = Dictionary(
            uniqueKeysWithValues: (previous?.cells ?? []).map { ($0.node.id, $0) })
        let resources = Dictionary(uniqueKeysWithValues: snapshot.nodes.map { ($0.id, $0) })
        let meeting = resources[rootID]?.meetingSource.flatMap { rootID == "meeting:" + $0.id ? $0 : nil }
        let recording = meeting.flatMap { MeetingPlaybackRecording(resources[rootID + ":recording"], source: $0) }
        meetingSource = meeting
        meetingRecording = recording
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
            var csvReads: [String: ResourceNode] = [:]
            let fileReferences = children.compactMap { child -> String? in
                guard
                    [BuiltinAction.resourceRead.rawValue, BuiltinAction.uiOpen.rawValue].contains(
                        child.actionCall?.name ?? ""),
                    let result = child.actionResult, !result.isError,
                    let id = child.actionCall?.arguments[ActionField.resourceID.rawValue]?.string,
                    let target = resources[id],
                    let path = target.filePath
                else { return nil }
                if ResourceViewKind.preferred(for: target) == .csv {
                    if child.actionCall?.name == BuiltinAction.resourceRead.rawValue,
                        case .object(let fields) = result.content,
                        let body = fields[ActionField.content.rawValue]?.string
                    {
                        var read = target
                        read.content = .textFile(path: path, body: body)
                        read.textPreviewTruncated = fields[ActionField.truncated.rawValue] == .bool(true)
                        csvReads[id] = read
                    }
                    return id
                }
                guard target.remoteFileSource == nil else { return nil }
                return MediaContent(source: path)?.kind == .image ? id : nil
            }
            let references =
                (node.contextIDs ?? []) + children.filter { $0.content.kind == .artifact || ResourceViewKind.preferred(for: $0) == .csv }.map(\.id)
                + fileReferences
            let attachments = references.compactMap { id -> Cell? in
                guard seen.insert(id).inserted, var attachment = csvReads[id] ?? resources[id],
                    let path = attachment.filePath
                else { return nil }
                // A file can appear in several messages. Each occurrence owns its interaction state.
                attachment.id = node.id + ":attachment:" + id
                attachment.parentID = node.id
                if ResourceViewKind.preferred(for: attachment) == .csv {
                    return .csv(attachment, resourceID: id, expanded: !activityState.collapsedGroups.contains(attachment.id))
                }
                guard attachment.remoteFileSource == nil, let media = MediaContent(source: path, title: attachment.title),
                      !inlineSources.contains(media.source) else { return nil }
                if Self.audioExtensions.contains(
                    URL(fileURLWithPath: path).pathExtension.lowercased())
                {
                    return .audio(attachment, resourceID: id)
                }
                return .media(attachment, media, resourceID: id)
            }
            return [cell] + attachments
        }
        csvAttachments = Dictionary(uniqueKeysWithValues: cells.compactMap { cell in
            guard case .csv(let attachment, let id, true) = cell else { return nil }
            var source = attachment
            source.id = id
            return (attachment.id, source)
        })
        let attachments = Set(cells.compactMap(\.attachmentID)).compactMap { resources[$0] }
        pinnedNodes = (records + attachments).filter { $0.chatPin?.isPinned == true && ChatPin.supports($0) }.sorted {
            if ($0.chatPin?.source == .user) != ($1.chatPin?.source == .user) {
                return $0.chatPin?.source == .user
            }
            return $0.chatPin!.date > $1.chatPin!.date
        }
        // A command owned by a tool already appears in that tool's details.
        let linked = Set(
            records.compactMap { node -> String? in
                guard case .object(let fields) = node.actionResult?.content else { return nil }
                return fields[ActionField.operationID.rawValue]?.string
            })
        let projected = Self.project(
            cells, linkedCommands: linked, resources: resources, snapshot: snapshot, state: activityState)
        displayCells = meeting == nil ? projected : projected.compactMap { cell in
            if recording != nil, case .audio(let attachment, _) = cell,
                attachment.meetingSource?.id == meeting?.id
            {
                return nil
            }
            guard case .markdown(let node, let text, let round) = cell else { return cell }
            if node.id == rootID + ":status", node.meetingSource?.id == meeting?.id {
                return MeetingTranscriptPresentation.statusWarning(text).map { .markdown(node, $0, round: round) }
            }
            return MeetingTranscriptPresentation.placeholder(for: node, rootID: rootID).map {
                .markdown(node, $0, round: round)
            } ?? cell
        }
    }

    private struct ActionGroup: Equatable {
        let owner: String?
        let round: Int?
    }

    private struct ReplyPlacement {
        var cellsAfter: [String: [Cell]] = [:]
        var actionRounds: [String: Int] = [:]
        var activeGroupEnd: String?
    }

    private static func project(
        _ cells: [Cell], linkedCommands: Set<String>, resources: [String: ResourceNode],
        snapshot: WorkspaceSnapshot, state: ActivityViewState
    ) -> [Cell] {
        var actions: [String: [ResourceNode]] = [:]
        for case .action(let action, _) in cells {
            if let parentID = action.parentID { actions[parentID, default: []].append(action) }
        }
        var replies: [String: ReplyPlacement] = [:]
        for cell in cells {
            guard case .markdown(let reply, _, _) = cell, reply.participant == nil,
                case .message(.assistant, let body) = reply.content else { continue }
            replies[reply.id] = placeReply(
                reply, body: body, actions: actions[reply.id] ?? [], snapshot: snapshot, state: state)
        }

        var projected: [Cell] = [], pending: [ResourceNode] = []
        var pendingGroup: ActionGroup?
        func flush() {
            guard let first = pending.first else { return }
            let activeReply = pendingGroup?.owner.flatMap { owner -> ResourceNode? in
                guard replies[owner]?.activeGroupEnd == pending.last?.id else { return nil }
                return resources[owner]
            }
            projected.append(.activity(first, ActivityPresentation(
                nodes: pending, snapshot: snapshot, thinkingResponse: activeReply, plannedBy: activeReply)))
            pending.removeAll()
            pendingGroup = nil
        }
        for cell in cells {
            switch cell {
            case .action(let action, _):
                let owner = action.parentID.flatMap { id -> String? in
                    guard case .message(.assistant, _) = resources[id]?.content else { return nil }
                    return id
                }
                let placement = owner.flatMap { replies[$0] }
                let group = ActionGroup(owner: owner, round: placement?.actionRounds[action.id])
                if group != pendingGroup { flush() }
                pendingGroup = group
                pending.append(action)
                if let after = placement?.cellsAfter[action.id], !after.isEmpty {
                    flush()
                    projected += after
                }
            case .command where linkedCommands.contains(cell.node.id):
                // Tool-owned output stays in its action disclosure.
                continue
            default:
                flush()
                if let placement = replies[cell.node.id] {
                    projected += placement.cellsAfter[cell.node.id] ?? []
                } else {
                    projected.append(cell)
                }
            }
        }
        flush()
        return projected
    }

    private static func placeReply(
        _ reply: ResourceNode, body: String, actions: [ResourceNode], snapshot: WorkspaceSnapshot,
        state: ActivityViewState
    ) -> ReplyPlacement {
        let turns = reply.modelTurns ?? []
        let activeToolRound = reply.status == .running && turns.last?.toolCalls.isEmpty == false
        let nextRoundStarted = reply.modelRoundThinking?[turns.count] != nil
            || (reply.agentRoundPrompts?.count ?? 0) > turns.filter { $0.role == .assistant }.count
        var placement = ReplyPlacement()
        var anchor = reply.id
        var remaining = body.utf8[...]

        func append(_ cell: Cell) { placement.cellsAfter[anchor, default: []].append(cell) }
        func appendThinking(_ summary: ModelThinkingSummary, round: Int?, live: Bool) {
            guard !summary.text.isEmpty else { return }
            var node = reply
            node.thinkingSummary = summary
            node.thinkingSummary?.isStreaming = live && summary.isStreaming
            let id = Cell.thinkingID(node, round: round)
            let expanded = state.expandedGroups.contains(id)
                || (Cell.liveThinking(node) && !state.collapsedGroups.contains(id))
            append(.thinking(node, expanded: expanded, round: round))
        }
        func appendText(_ text: String, round: Int?, final: Bool) {
            var node = reply
            node.content = .message(role: .assistant, body: text)
            if final {
                node.thinkingSummary = nil
                let pending = messageText(node, body: text)
                let output = ModelFailurePresentation.output(for: node)
                append(.markdown(node, pending + (output.isEmpty ? "" : (pending.isEmpty ? "" : "\n\n") + output),
                                 round: round))
            } else if text.contains(where: { !$0.isWhitespace }) {
                node.status = .complete
                node.modelReplySeconds = nil
                node.connectionUsage = nil
                append(.markdown(node, text, round: round))
            }
        }

        // Older snapshots kept one summary for the whole reply. Its individual
        // rounds cannot be recovered, so retain it at the reply's original position.
        if let summary = reply.thinkingSummary {
            appendThinking(summary, round: nil, live: actions.isEmpty && !activeToolRound)
        }

        var finalRound = turns.count
        var finalText = ""
        for (index, turn) in turns.enumerated() where turn.role == .assistant {
            // The aggregate body also holds partial or edited text. Only consume
            // round text that still matches the saved body byte for byte.
            let bytes = turn.content.utf8
            let text = remaining.starts(with: bytes) ? turn.content : ""
            remaining = remaining.dropFirst(text.utf8.count)
            if index == turns.count - 1, turn.toolCalls.isEmpty, remaining.isEmpty, !nextRoundStarted {
                finalRound = index
                finalText = text
                break
            }
            if let summary = reply.modelRoundThinking?[index] {
                appendThinking(summary, round: index, live: false)
            }
            let isActiveToolRound = activeToolRound && index == turns.count - 1
            let roundText = isActiveToolRound ? text + String(decoding: remaining, as: UTF8.self) : text
            appendText(roundText, round: index, final: false)
            let callIDs = Set(turn.toolCalls.map(\.id))
            let batch = actions.filter { action in
                action.actionCall.map { callIDs.contains($0.id) } == true
            }
            for action in batch { placement.actionRounds[action.id] = index }
            if let last = batch.last {
                anchor = last.id
            }
            if isActiveToolRound {
                if let last = batch.last {
                    placement.activeGroupEnd = last.id
                } else {
                    let activity = ActivityPresentation(
                        nodes: [], snapshot: snapshot, thinkingResponse: reply, plannedBy: reply)
                    if !activity.items.isEmpty { append(.activity(reply, activity)) }
                }
                return placement
            }
        }
        if let last = actions.last, placement.actionRounds[last.id] == nil { anchor = last.id }
        finalText += String(decoding: remaining, as: UTF8.self)
        let summary = reply.modelRoundThinking?[finalRound]
        if let summary { appendThinking(summary, round: finalRound, live: true) }

        let hasText = finalText.contains { !$0.isWhitespace }
        if reply.status == .running, !hasText {
            if summary?.text.isEmpty == false || (anchor == reply.id && reply.thinkingSummary?.text.isEmpty == false) {
                return placement
            }
            if anchor != reply.id {
                placement.activeGroupEnd = anchor
                return placement
            }
        }
        if reply.status == .complete, !hasText,
            anchor != reply.id || turns.contains(where: { !$0.toolCalls.isEmpty })
        {
            return placement
        }
        appendText(finalText, round: finalRound, final: true)
        return placement
    }

    private func contentWidth(_ cell: Cell, available: Double) -> Double {
        switch cell {
        case .media(_, let media, _) where media.kind == .image && media.local: return available
        case .media, .audio: return min(560, available)
        default: return available
        }
    }
    private func spacing(after index: Int) -> Double {
        let cells = displayCells
        guard index + 1 < cells.count else { return 0 }
        let next = cells[index + 1]
        if next.node.participant != nil { return 18 }
        if case .message(.user, _) = next.node.content { return UISpacing.md.points }
        if case .audio = next { return UISpacing.xs.points }
        if case .message(.user, _) = cells[index].node.content,
           case .message(.assistant, _) = next.node.content
        {
            return UISpacing.xs.points
        }
        return UISpacing.sm.points
    }
    func measured(width: Double, lineNumbers: Bool = false) -> Notebook {
        let cells = displayCells
        let measureWidth = meetingSource == nil ? width : min(width, MeetingTranscriptPresentation.maximumWidth)
        let layout = ChatMessageLayout(width: measureWidth, lineNumbers: lineNumbers)
        var copy = self
        copy.numbered = lineNumbers
        copy.measuredWidth = width
        copy.cellWidths = cells.map { contentWidth($0, available: layout.contentWidth) }
        copy.markdownLayouts = Dictionary(
            uniqueKeysWithValues: cells.enumerated().compactMap { index, cell in
                if case .markdown(_, let text, _) = cell {
                    return (
                        index,
                        Self.markdownCache.layout(
                            text, width: copy.cellWidths[index], style: cell.markdownStyle)
                    )
                }
                if case .thinking(let node, true, _) = cell, let summary = node.thinkingSummary {
                    return (index, Self.markdownCache.layout(summary.text, width: copy.cellWidths[index], style: .transcript))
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
        var lines: [TranscriptLine] = [], y = Self.verticalInset
        copy.meetingTurns = []
        for (index, cell) in cells.enumerated() {
            let height = copy.measuredHeights[index]
            if let recording = meetingRecording, let participant = cell.node.participant,
                participant.start.isFinite, participant.end.isFinite,
                participant.end > max(recording.start, participant.start)
            {
                copy.meetingTurns.append(.init(id: cell.node.id, start: max(recording.start, participant.start),
                    end: participant.end, y: y))
            }
            if cell.headerHeight > 0 {
                if cell.node.participant != nil {
                    lines.append(.init(y: y + 5, height: 20, text: cell.headerLabel, x: 28, size: 12))
                } else {
                    let inset = UISpacing.xs.points
                    lines.append(.init(y: y + inset, height: min(20, cell.headerHeight - inset), text: cell.headerLabel))
                }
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
                lines.append(.init(y: y + 8, height: 20, text: activity.summary, x: 34, size: 12))
            } else if cell.headerHeight == 0 {
                lines.append(.init(y: y, height: height))
            }
            y += height + spacing(after: index)
        }
        copy.navigationLines = lines.sorted { $0.y < $1.y }
        copy.meetingTurns.sort { $0.start == $1.start ? $0.y < $1.y : $0.start < $1.start }
        var latestEnd = 0.0
        copy.meetingTurnEnds = copy.meetingTurns.map { turn in
            latestEnd = max(latestEnd, turn.end)
            return latestEnd
        }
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
        guard !cells.isEmpty else { return 0 }
        let measureWidth = meetingSource == nil ? width : min(width, MeetingTranscriptPresentation.maximumWidth)
        let layout = ChatMessageLayout(width: measureWidth, lineNumbers: numbered)
        let content =
            measuredWidth == width
            ? measuredHeights.reduce(0, +)
            : cells.reduce(0) { $0 + cellHeight($1, width: contentWidth($1, available: layout.contentWidth)) }
        return 2 * Self.verticalInset + content + cells.indices.reduce(0) { $0 + spacing(after: $1) }
    }
    public func scrollOffset(_ proposed: Double, in viewport: Rect) -> Double {
        guard proposed.isFinite else { return 0 }
        return min(max(0, proposed), max(0, height(width: viewport.width) - transcriptHeight(in: viewport)))
    }
    private func afterMeetingHeader(_ rect: Rect) -> Rect {
        guard meetingSource != nil else { return rect }
        let height = MeetingPlaybackHeader.height(in: rect, hasRecording: meetingRecording != nil)
        return MeetingTranscriptPresentation.column(Rect(rect.x, rect.y + height, rect.width, rect.height - height))
    }
    public func transcriptHeight(in viewport: Rect) -> Double {
        let rect = afterMeetingHeader(viewport)
        return max(0, rect.height - ChatPinLayout.height(in: rect, hasPins: !pinnedNodes.isEmpty))
    }
    public func meetingTurn(atAudioTime time: Double) -> MeetingPlaybackTurn? {
        guard let meetingRecording, time.isFinite, time >= 0 else { return nil }
        let time = time + meetingRecording.start
        var low = 0, high = meetingTurns.count
        while low < high {
            let midpoint = (low + high) / 2
            if meetingTurns[midpoint].start <= time { low = midpoint + 1 }
            else { high = midpoint }
        }
        while low > 0, meetingTurnEnds[low - 1] > time {
            low -= 1
            if meetingTurns[low].end > time { return meetingTurns[low] }
        }
        return nil
    }
    public func meetingScrollAnchor(for turn: MeetingPlaybackTurn, in viewport: Rect) -> Double {
        scrollOffset(turn.y - min(36, transcriptHeight(in: viewport) * 0.16), in: viewport)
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
        pointer: (x: Double, y: Double)? = nil, csvState: CanvasState? = nil, tabID: String? = nil,
        meetingPlayback: MeetingPlaybackDisplay = .init(), meetingCapture: MeetingCaptureDisplay? = nil,
        into list: inout DisplayList
    ) {
        guard rect.width.isFinite, rect.width > 0, rect.height > 0 else { return }
        if numbered != (lineNumbers != .off) || measuredWidth != rect.width {
            measured(width: rect.width, lineNumbers: lineNumbers != .off).draw(
                snapshot: snapshot, in: rect, scroll: scroll, playingAudioID: playingAudioID,
                owner: owner, sessionKind: sessionKind, focused: focused, selectedPinID: selectedPinID,
                lineNumbers: lineNumbers, cursor: cursor, pointer: pointer, csvState: csvState, tabID: tabID,
                meetingPlayback: meetingPlayback, meetingCapture: meetingCapture, into: &list)
            return
        }
        if let meetingSource {
            MeetingPlaybackHeader.draw(meetingSource, rootID: rootID, recording: meetingRecording,
                display: meetingPlayback, capture: meetingCapture, paneID: owner?.paneID ?? rootID,
                in: rect, into: &list)
        }
        let bodyViewport = afterMeetingHeader(rect)
        let cells = displayCells
        if cells.isEmpty {
            UISessionState.draw(sessionKind, in: bodyViewport, owner: owner, focused: focused, into: &list)
            return
        }
        let offset = scrollOffset(scroll, in: rect)
        let transcriptViewport = ChatPinLayout.draw(
            pinnedNodes, snapshot: snapshot, selectedID: selectedPinID,
            owner: owner?.paneID ?? rootID, in: bodyViewport, into: &list)
        let layout = ChatMessageLayout(width: transcriptViewport.width, lineNumbers: numbered)
        let rect = Rect(
            transcriptViewport.x + layout.inset + layout.numberWidth, transcriptViewport.y,
            layout.contentWidth, transcriptViewport.height)
        let active = cursor?.rootID == rootID
            ? min(max(0, cursor?.row ?? 0), max(0, navigationLines.count - 1))
            : (navigationLines.firstIndex { $0.y + $0.height > offset } ?? 0)
        list.commands.append(.clip(transcriptViewport))
        for (index, line) in navigationLines.enumerated() {
            let y = rect.y + line.y - offset
            guard y + line.height > rect.y, y < rect.y + rect.height else { continue }
            if lineNumbers != .off {
                let target = Rect(transcriptViewport.x + layout.inset, y,
                    max(0, layout.numberWidth - UISpacing.sm.points), min(24, line.height))
                list.commands.append(.rightText(target, lineNumbers.label(row: index, active: active), 11,
                                                index == active ? .accent : .muted, true))
                if let owner {
                    list.hits.append(HitRegion(target.clipped(to: transcriptViewport), .transcriptLine,
                        PaneControlTarget(owner.paneID, String(index)).encoded,
                        accessibility: .init(label: "Go to line \(index + 1)")))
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
        var y = rect.y + Self.verticalInset - offset
        var transcript = SelectableDocument(text: selectionText ?? "", viewport: transcriptViewport, lines: [])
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
            let width = cellWidths[index], x = rect.x
            let height = measuredHeights[index]
            defer {
                y += height + spacing(after: index)
                textOffset += selectionTexts[index].utf16.count + 1
            }
            guard y + height >= rect.y, y < rect.y + rect.height else { continue }
            let viewport = Rect(x, y, width, height), visible = viewport.clipped(to: rect),
                firstDocument = list.textDocuments.count
            if case .activity = cell {
            } else {
                let target = cell.attachmentID.flatMap { snapshot.node($0) } ?? cell.node
                MessageRunDetails.registerContext(target, owner: owner,
                    in: Rect(x, y, rect.width, height), viewport: rect, into: &list)
            }
            switch cell {
            case .thinking(let node, _, let round):
                let header = Rect(x, y, width, cell.headerHeight)
                let expanded = markdownLayouts[index] != nil
                let inset = UISpacing.md.points
                let labelRect = Rect(x + inset, y + (cell.headerHeight - 18) / 2, max(0, width - 3 * inset), 18)
                list.activityBackground(header)
                list.commands.append(.text(labelRect, cell.headerLabel, 11, .muted, false))
                list.commands.append(.icon(Rect(x + width - 20, y + (header.height - 12) / 2, 12, 12),
                                           expanded ? .chevronDown : .chevronRight, .muted))
                let target = header.clipped(to: rect)
                if target.height > 0 {
                    var hit = HitRegion(target, .activityGroup, Cell.thinkingID(node, round: round),
                                        accessibility: .init(label: cell.headerLabel))
                    hit.accessibility.expanded = expanded
                    list.hits.append(hit)
                    transcript.lines.append(.init(rect: labelRect, text: cell.headerLabel, start: textOffset,
                                                  size: 11, mono: false))
                }
                if let layout = markdownLayouts[index] {
                    let body = Rect(x, y + header.height, width, layout.height)
                    let clipped = body.clipped(to: rect)
                    MarkdownRenderer().draw(layout: layout, in: clipped, scroll: clipped.y - body.y,
                                            namespace: Cell.thinkingID(node, round: round), into: &list)
                }
            case .markdown(let node, let text, let round):
                let layout = markdownLayouts[index]
                    ?? Self.markdownCache.layout(text, width: width, style: cell.markdownStyle)
                if case .message(let role, _) = node.content {
                    let label = cell.headerLabel
                    let activeTurn = node.participant != nil && meetingPlayback.activeTurn == node.id
                    let seekableTurn = node.participant.flatMap { participant in
                        meetingRecording.map { participant.end.isFinite && participant.start.isFinite
                            && participant.end > max($0.start, participant.start) }
                    } == true
                    if activeTurn {
                        list.commands.append(.rounded(viewport, 8, .accent.opacity(0.09)))
                    } else if meetingSource != nil, node.participant == nil, role == .assistant,
                              ResponseStatus(node).needsRecovery {
                        list.commands.append(.rounded(viewport, 8, .raised.opacity(0.65)))
                    }
                    if seekableTurn {
                        let target = PaneControlTarget(owner?.paneID ?? rootID, node.id).encoded
                        var seek = HitRegion(visible, .meetingSeek, target, accessibility: .init(label: "Seek to " + label))
                        seek.keyboardID = target + ":meeting-seek"
                        list.hits.append(seek)
                    }
                    if let participant = node.participant {
                        if let speaker = MeetingTranscriptPresentation.drawSpeaker(participant, node: node,
                            active: activeTurn, seekable: seekableTurn, in: Rect(x, y, width, cell.headerHeight),
                            viewport: rect, textOffset: textOffset, into: &list)
                        {
                            transcript.lines.append(speaker)
                        }
                    } else if cell.headerHeight > 0 {
                        let labelRect: Rect
                        if role == .assistant {
                            let status = ResponseStatus(node),
                                header = Rect(x, y, width, cell.headerHeight)
                            UIResponseStatus.draw(status, in: header, viewport: rect, into: &list)
                            labelRect = UIResponseStatus.labelRect(status, in: header)
                        } else {
                            let inset = UISpacing.md.points
                            labelRect = Rect(x + inset, y + UISpacing.xs.points,
                                max(0, width - 2 * inset), 16)
                            list.text(label, labelRect.x, labelRect.y, labelRect.width, size: 10, ink: .muted)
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
                    let firstCommand = list.commands.count
                    MarkdownRenderer().draw(
                        layout: layout, in: clipped, scroll: clipped.y - body.y,
                        namespace: round.flatMap { $0 == 0 ? nil : node.id + ":round:\($0)" } ?? node.id,
                        into: &list)
                    if meetingSource != nil, MeetingTranscriptPresentation.placeholder(for: node, rootID: rootID) != nil {
                        MeetingTranscriptPresentation.dimPlaceholder(in: &list.commands, from: firstCommand)
                    }
                    if cell.footerHeight > 0 && ResponseStatus(node).needsRecovery {
                        UIResponseStatus.recovery(
                            in: Rect(
                                x, y + height - cell.footerHeight, rect.width, cell.footerHeight),
                            viewport: rect,
                            target: owner.map { PaneControlTarget($0.paneID, node.id) }, into: &list
                        )
                    }
                    if cell.footerHeight > 0, MessageRunSummary.supports(node) {
                        let bounds = Rect(x, y, rect.width, height).clipped(to: rect)
                        let hovered = pointer.map { bounds.contains($0.x, $0.y) } ?? false
                        let selected = cursor?.rootID == rootID && navigationLines.indices.contains(active)
                            && (y..<(y + height)).contains(rect.y + navigationLines[active].y - offset)
                        if hovered || selected, let label = MessageRunSummary(node).timingLabel,
                            bounds.height >= 18 {
                            let run = CTLineCreateWithAttributedString(TextTypography.attributed(
                                [StyledTextRun(label, .muted)], size: 10))
                            let labelWidth = min(bounds.width, CTLineGetTypographicBounds(run, nil, nil, nil) + 12)
                            let tag = Rect(bounds.x + bounds.width - labelWidth, bounds.y + bounds.height - 18,
                                labelWidth, 18)
                            list.commands.append(.rounded(tag, 4, .panel))
                            list.commands.append(.rightText(tag.inset(3), label, 10, .muted, false))
                        }
                    }
                } else {
                    let body = Rect(x, y, width, height - cell.footerHeight)
                    let clipped = body.clipped(to: rect)
                    MarkdownRenderer().draw(
                        layout: layout, in: clipped, scroll: clipped.y - y, namespace: node.id,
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
                activity.draw(in: viewport, viewport: rect, state: activityState, owner: owner, into: &list)
                if let reply = activity.thinkingResponse {
                    MessageRunDetails.registerContext(
                        reply, owner: owner, in: Rect(x, y, width, ActivityPresentation.summaryHeight),
                        viewport: rect, into: &list)
                }
            case .csv(let node, let id, let expanded):
                let header = Rect(x, y, width, 32)
                list.commands.append(.icon(Rect(x + 6, y + 10, 12, 12), expanded ? .chevronDown : .chevronRight, .muted))
                list.text(node.title, x + 24, y + 7, width - 32, size: 13)
                var disclosure = HitRegion(header, .activityGroup, node.id, accessibility: .init(label: node.title))
                disclosure.accessibility.expanded = expanded
                list.hits.append(disclosure)
                guard expanded else { continue }
                let grid = Rect(x, y + header.height, width, height - header.height).clipped(to: rect)
                let source = node.withFullPreviewText(csvState?.fullPreviewText[id])
                guard case .textFile(_, let body) = source.content else {
                    let detail = csvState?.previewFailures[id]
                        ?? (source.binaryPreviewConfirmed == true ? "CSV preview needs a text file" : "Loading CSV…")
                    list.text(detail, grid.x + 12, grid.y + 8, grid.width - 24, size: 12, ink: .muted)
                    continue
                }
                let key = tabID.map { PaneControlTarget($0, node.id).encoded } ?? node.id
                CSVPreview.draw(body, partial: source.textPreviewTruncated == true, id: id,
                    owner: owner.map { PaneControlTarget($0.paneID, node.id).encoded }, focused: false,
                    in: grid, scroll: csvState?.csvInlineScroll[key] ?? 0,
                    horizontalScroll: csvState?.csvHorizontalScroll[key] ?? 0,
                    selection: csvState?.csvSelections[key], widths: csvState?.csvColumnWidths[key] ?? [:],
                    resizeGuide: csvState?.csvResizeGuide?.tab == key ? csvState?.csvResizeGuide?.x : nil,
                    showsSource: false, options: csvState?.csvOptions[key] ?? .init(), into: &list)
            case .audio(let node, let resourceID):
                if let media = MediaContent(
                    source: node.filePath ?? "", title: node.title, kind: .audio)
                {
                    media.draw(
                        in: viewport, viewport: rect, id: node.id, audioResourceID: resourceID,
                        compactAudio: node.meetingSource != nil, into: &list)
                }
            case .media(let node, let media, _):
                media.draw(in: viewport, viewport: rect, id: node.id, into: &list)
            }
            for i in firstDocument..<list.textDocuments.count {
                let roleOffset: Int
                roleOffset = cell.textPrefix.utf16.count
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
