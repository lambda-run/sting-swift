import OneShotUI
import Foundation
import StingProtocol

extension DisplayList {
    mutating func activityBackground(_ rect: Rect) {
        commands.append(.rounded(rect, 8, .raised.opacity(0.5)))
        commands.append(.roundedStroke(rect.inset(0.5), 8, 1, .line))
    }
}

/// Disclosure state belongs to the view; recorded tool events remain untouched.
public struct ActivityViewState: Sendable, Equatable {
    public var expandedGroups: Set<String> = []
    public var collapsedGroups: Set<String> = []
    public var expandedItems: Set<String> = []
    public var graphGroups: Set<String> = []
    public init() {}

    public mutating func toggleGroup(_ id: String, isExpanded: Bool) {
        if isExpanded {
            expandedGroups.remove(id)
            collapsedGroups.insert(id)
        } else {
            collapsedGroups.remove(id)
            expandedGroups.insert(id)
        }
    }
}

public struct ActivityPresentation: Sendable {
    static let summaryHeight = 36.0
    private static let failureHeight = 58.0
    public struct Item: Sendable {
        public let node: ResourceNode
        public let action: ActionPresentation?
        let elapsed: Double?
        let isPlanned: Bool
        var command: String? {
            if case .process(let command) = node.content { return command }
            return node.actionCall?.arguments[ActionField.command.rawValue]?.string
        }
        public var title: String {
            if let command, let firstLine = command.split(whereSeparator: \.isNewline).first {
                return String(firstLine)
            }
            return action?.title ?? node.title
        }
        public var status: ActionPresentation.Status { action?.status ?? .operation(node.status) }
        var statusTitle: String { status == .operation(.idle) ? "Planned" : status.title }
        public var text: String { action?.text ?? node.output }
        public var code: Bool { action?.code ?? true }
        public var rows: [ActionPresentation.Row] { action?.rows ?? [] }
        public var operationID: String? {
            ActivityPresentation.operationID(for: node)
        }
        var rowDetail: String {
            if status.hasDiagnostic, let exit = action?.exitCode ?? node.execution?.exitCode,
                exit != 0
            {
                return "Exit \(exit)"
            }
            guard status == .operation(.complete) else { return statusTitle }
            guard let elapsed else { return "" }
            return elapsed < 1
                ? "<1s" : elapsed.formatted(.number.precision(.fractionLength(0...1))) + "s"
        }
        var failureExcerpt: String? {
            if let action { return action.failureExcerpt }
            return FailureDiagnostic.excerpt(
                from: TerminalText.snapshot(node.output, columns: node.terminalSize?.columns ?? 100),
                preferFirst: false)
        }
        public func bodyHeight(width: Double) -> Double {
            let textHeight =
                text.isEmpty
                ? 0
                : (code
                    ? SourceTextLayout(text).height
                    : MarkdownRenderer.height(markdown: text, width: width))
            return (action == nil ? 0 : 24) + Double(rows.count) * 32 + textHeight + 8
        }
    }
    public let items: [Item]
    let thinkingResponse: ResourceNode?
    private let failureIndex: Int?
    private let failureText: [String]
    private var headerHeight: Double {
        Self.summaryHeight + (failureIndex == nil ? 0 : Self.failureHeight + 6)
    }
    public var id: String { items.first?.node.id ?? "" }
    public init(nodes: [ResourceNode], snapshot: WorkspaceSnapshot) {
        self.init(nodes: nodes, snapshot: snapshot, thinkingResponse: nil)
    }
    init(
        nodes: [ResourceNode], snapshot: WorkspaceSnapshot, thinkingResponse: ResourceNode?,
        plannedBy reply: ResourceNode? = nil
    ) {
        self.thinkingResponse = thinkingResponse
        let recorded = nodes.map {
            Item(
                node: $0,
                action: $0.actionCall == nil && $0.actionResult == nil
                    ? nil : ActionPresentation(node: $0, snapshot: snapshot),
                elapsed: Self.elapsed(for: $0, snapshot: snapshot), isPlanned: false)
        }
        var planned: [Item] = []
        if let reply, reply.status == .running, let calls = reply.modelTurns?.last?.toolCalls,
            !calls.isEmpty
        {
            let started = Set(snapshot.children(of: reply.id).compactMap { $0.actionCall?.id })
            planned = calls.filter { !started.contains($0.id) }.map { call in
                var node = ResourceNode(
                    id: reply.id + ":planned:" + call.id, parentID: reply.id, title: call.name,
                    content: .message(role: .tool, body: ""), status: .idle)
                node.actionCall = call
                return Item(node: node, action: ActionPresentation(node: node, snapshot: snapshot),
                            elapsed: nil, isPlanned: true)
            }
        }
        items = recorded + planned
        failureIndex = items.lastIndex { $0.status.hasDiagnostic }
        if let index = failureIndex {
            let item = items[index]
            failureText = [item.failureExcerpt ?? "No diagnostic output recorded.", item.title,
                           "Action \(index + 1) of \(items.count) · " + item.rowDetail]
        } else {
            failureText = []
        }
    }
    private static func operationID(for node: ResourceNode) -> String? {
        guard case .object(let fields) = node.actionResult?.content else { return nil }
        return fields[ActionField.operationID.rawValue]?.string
    }
    static func elapsed(for node: ResourceNode, snapshot: WorkspaceSnapshot) -> Double? {
        var record = node
        if let operation = snapshot.node(operationID(for: node)), operation.content.kind == .process {
            record = operation
        }
        guard record.status == .complete else { return nil }
        let seconds = record.operationDuration ?? record.communications?.last { $0.kind == .toolResult }
            .map { $0.createdAt.timeIntervalSince(record.createdAt) }
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }
    private var status: ActionPresentation.Status {
        // Active work remains visible; otherwise attention takes precedence
        // over stopped/waiting records. Only an all-complete group gets a check.
        let precedence: [ActionPresentation.Status] = [
            .operation(.running), .operation(.failed), .declined, .operation(.offline),
            .operation(.cancelled), .operation(.idle),
        ]
        for candidate in precedence {
            if items.contains(where: { $0.status == candidate }) { return candidate }
        }
        return .operation(.complete)
    }
    public var summary: String {
        guard !items.isEmpty else { return "No activity" }
        let count = "\(items.count) " + (items.count == 1 ? "action" : "actions")
        if status == .operation(.running) {
            if items.count == 1 { return "Running 1 action" }
            let complete = items.count { $0.status == .operation(.complete) }
            return "Running · \(complete)/\(items.count) done"
        }
        let progress = thinkingResponse == nil ? "" : "Thinking… · "
        let failed = items.count { $0.status == .operation(.failed) }
        let declined = items.count { $0.status == .declined }
        if failed == items.count { return progress + count + " failed" }
        if declined == items.count { return progress + count + " declined" }
        if failed + declined > 0 {
            var parts = [progress + count]
            if failed > 0 { parts.append("\(failed) failed") }
            if declined > 0 { parts.append("\(declined) declined") }
            return parts.joined(separator: " · ")
        }
        switch status {
        case .operation(.offline): return progress + count + " · offline"
        case .operation(.cancelled): return progress + count + " · stopped"
        case .operation(.idle): return progress + count + " · planned"
        default: return progress + count + " completed"
        }
    }
    private func isExpanded(_ state: ActivityViewState) -> Bool {
        state.expandedGroups.contains(id)
            || ((thinkingResponse != nil || items.last?.isPlanned == true)
                && !state.collapsedGroups.contains(id))
    }
    public func height(width: Double, state: ActivityViewState) -> Double {
        guard !items.isEmpty else { return 0 }
        guard isExpanded(state) else { return headerHeight }
        return headerHeight
            + items.reduce(0) { height, item in
                height + 34
                    + (!item.isPlanned && state.expandedItems.contains(item.node.id)
                        ? item.bodyHeight(width: bodyWidth(width, state: state, item: item)) : 0)
            }
    }
    private func drawMarker(
        _ status: ActionPresentation.Status, in rect: Rect, into list: inout DisplayList
    ) {
        switch status {
        case .operation(.complete): list.commands.append(.icon(rect, .check, .success))
        case .operation(.failed): list.commands.append(.icon(rect, .close, .danger))
        case .operation(.idle): list.commands.append(.icon(rect, .question, .muted))
        default: status.drawIndicator(in: rect, into: &list)
        }
    }
    private func indent(_ item: Item, state: ActivityViewState) -> Double {
        guard state.graphGroups.contains(id) else { return 16 }
        let ids = Set(items.map { $0.node.id })
        var parent = item.node.parentID, seen = Set<String>(), depth = 0
        while let current = parent, ids.contains(current), seen.insert(current).inserted,
            let node = items.first(where: { $0.node.id == current })?.node
        {
            depth += 1
            parent = node.parentID
        }
        return 24 + Double(min(depth, 6)) * 20
    }
    private func bodyWidth(_ width: Double, state: ActivityViewState, item: Item) -> Double {
        max(1, width - indent(item, state: state) - 48)
    }
    public func selectableText(width: Double, state: ActivityViewState) -> String {
        guard isExpanded(state) else { return failureText.joined(separator: "\n") }
        let bodies = items.filter { !$0.isPlanned && state.expandedItems.contains($0.node.id) && !$0.text.isEmpty }.map {
            item in
            item.code
                ? SourceTextLayout(item.text).text
                : MarkdownRenderer.selectableText(
                    markdown: item.text, width: bodyWidth(width, state: state, item: item))
        }
        return (failureText + bodies).joined(separator: "\n")
    }
    private func drawFailure(
        at index: Int, expanded: Bool, owner: PaneControlTarget?, in rect: Rect, viewport: Rect, selection: inout SelectableDocument,
        into list: inout DisplayList
    ) {
        let item = items[index]
        let panel = Rect(
            rect.x + 8, rect.y + Self.summaryHeight, max(0, rect.width - 16), Self.failureHeight)
        let visible = panel.clipped(to: viewport).clipped(to: rect)
        guard visible.width > 0, visible.height > 0 else { return }
        MessageRunDetails.registerContext(item.node, owner: owner, in: visible, viewport: viewport, into: &list)
        list.commands.append(.clip(visible))
        defer { list.commands.append(.unclip) }
        list.commands.append(.rounded(panel, 6, item.status.ink.opacity(0.10)))
        let textX = panel.x + 8, width = max(0, panel.width - 16)
        let canOpen = ChatPin.supports(item.node)
        let showOpenLabel = canOpen && width >= 260
        let openWidth = showOpenLabel ? 104.0 : (canOpen ? 24 : 0)
        let styles: [(width: Double, ink: Ink, mono: Bool)] = [
            (max(0, width - openWidth), item.status.ink, false),
            (width, .text, item.command != nil), (width, .muted, false),
        ]
        var offset = 0
        for (line, style) in styles.enumerated() {
            let text = failureText[line]
            let row = Rect(textX, panel.y + 3 + Double(line) * 17, style.width, 11 * 1.6)
            if row.clipped(to: visible).height > 0, row.width > 0 {
                list.commands.append(.text(row, text, 11, style.ink, style.mono))
                selection.lines.append(.init(rect: row, text: text, start: offset, size: 11, mono: style.mono))
            }
            offset += text.utf16.count + 1
        }
        if canOpen {
            if showOpenLabel {
                list.text(expanded ? "Hide output" : "Show output", textX + width - openWidth + 8, panel.y + 3, 74,
                          size: 10, ink: .accent)
            }
            list.commands.append(
                .icon(Rect(panel.x + panel.width - 22, panel.y + 5, 14, 14),
                      expanded ? .chevronDown : .chevronRight, .accent))
            var hit = HitRegion(
                visible, .activityFailure, item.node.id,
                accessibility: .init(label: (expanded ? "Hide" : "Show") + " output for " + failureText[2] + " · " + item.title))
            hit.keyboardID = "chat.activity.failure:" + item.node.id
            hit.accessibility.parentID = id
            hit.accessibility.expanded = expanded
            hit.accessibility.help = failureText[0]
            list.hits.append(hit)
        }
    }
    public func draw(
        in rect: Rect, viewport: Rect, state: ActivityViewState, owner: PaneControlTarget? = nil, into list: inout DisplayList
    ) {
        guard !items.isEmpty else { return }
        let expanded = isExpanded(state), graph = state.graphGroups.contains(id)
        let headerStatus = status
        let graphWidth = expanded ? 48.0 : 0, chevronX = rect.x + rect.width - graphWidth - 20
        list.commands.append(.clip(viewport))
        defer { list.commands.append(.unclip) }
        list.activityBackground(rect)
        let headerMarker = Rect(rect.x + 12, rect.y + 11, 14, 14)
        if expanded, headerStatus == .operation(.running) {
            list.commands.append(.icon(headerMarker, .star, .muted))
        } else if thinkingResponse != nil {
            UILoadingIndicator.draw(in: headerMarker, ink: .accent, into: &list)
        } else {
            drawMarker(headerStatus, in: headerMarker, into: &list)
        }
        list.text(
            summary, rect.x + 34, rect.y + 8, max(0, chevronX - rect.x - 42), size: 12,
            ink: thinkingResponse == nil ? headerStatus.ink : .muted)
        list.commands.append(
            .icon(
                Rect(chevronX, rect.y + 12, 12, 12), expanded ? .chevronDown : .chevronRight, .muted
            ))
        list.hits.append(
            HitRegion(
                Rect(rect.x, rect.y, max(0, rect.width - graphWidth), Self.summaryHeight)
                    .clipped(to: viewport),
                .activityGroup, id,
                accessibility: .init(label: (expanded ? "Collapse" : "Expand") + " activity: " + summary)))
        list.hits[list.hits.count - 1].accessibility.expanded = expanded
        list.hits[list.hits.count - 1].keyboardID = id
        MessageRunDetails.registerContext(items[failureIndex ?? 0].node, owner: owner,
            in: Rect(rect.x, rect.y, rect.width, Self.summaryHeight), viewport: viewport, into: &list)
        if expanded {
            list.text(
                graph ? "List" : "Graph", rect.x + rect.width - graphWidth + 4, rect.y + 9,
                graphWidth - 8, size: 11,
                ink: .accent)
            list.hits.append(
                HitRegion(
                    Rect(rect.x + rect.width - graphWidth, rect.y, graphWidth, Self.summaryHeight)
                        .clipped(to: viewport),
                    .activityGraph, id,
                    accessibility: .init(label: graph ? "Show activity list" : "Show activity graph")))
        }
        var selection = SelectableDocument(
            text: selectableText(width: rect.width, state: state), viewport: viewport, lines: [])
        defer { if !selection.text.isEmpty { list.textDocuments.append(selection) } }
        if let failureIndex {
            drawFailure(at: failureIndex, expanded: expanded && state.expandedItems.contains(items[failureIndex].node.id),
                        owner: owner, in: rect, viewport: viewport, selection: &selection, into: &list)
        }
        guard expanded else { return }
        var y = rect.y + headerHeight
        var textOffset = failureText.reduce(0) { $0 + $1.utf16.count + 1 }
        for (index, item) in items.enumerated() {
            let left = indent(item, state: state),
                width = bodyWidth(rect.width, state: state, item: item),
                open = !item.isPlanned && state.expandedItems.contains(item.node.id)
            let row = Rect(rect.x + left, y, max(0, rect.width - left - 8), 34)
            if !item.isPlanned {
                let height = row.height + (open ? item.bodyHeight(width: width) : 0)
                MessageRunDetails.registerContext(item.node, owner: owner,
                    in: Rect(row.x, y, row.width, height), viewport: viewport, into: &list)
            }
            let marker = Rect(row.x + 1, y + 8, 16, 16)
            if graph {
                list.commands.append(
                    .line(rect.x + left - 12, rect.y + headerHeight, rect.x + left - 12, y + 17, 1, .line))
                list.commands.append(
                    .line(rect.x + left - 12, y + 17, rect.x + left - 2, y + 17, 1, .line))
            } else if index + 1 < items.count {
                let detailHeight = open ? item.bodyHeight(width: width) : 0
                let ink = Ink.muted.opacity(item.status == .operation(.complete) ? 1 : 0.45)
                list.commands.append(.line(row.x + 9, y + 26, row.x + 9, y + 40 + detailHeight, 1.5, ink))
            }
            drawMarker(item.status, in: marker, into: &list)
            if !item.isPlanned {
                list.commands.append(
                    .icon(Rect(row.x + 22, y + 11, 10, 10), open ? .chevronDown : .chevronRight, .muted))
            }
            let controlsWidth = !item.isPlanned && ChatPin.supports(item.node) && row.width >= 56 ? 56.0 : 0
            let detail = item.rowDetail
            let statusWidth = row.width - controlsWidth >= 170 && !detail.isEmpty ? 58.0 : 0
            let titleWidth = max(0, row.width - 40 - controlsWidth - statusWidth)
            list.text(
                item.title, row.x + 36, y + 8, titleWidth, size: 12,
                ink: item.status.hasDiagnostic ? item.status.ink
                    : (item.status == .operation(.idle) ? .muted : .text), mono: item.command != nil)
            if statusWidth > 0 {
                let right = row.x + row.width - controlsWidth
                list.commands.append(
                    .rightText(Rect(right - statusWidth, y + 9, statusWidth - 8, 16), detail,
                        10, item.status.ink, false))
            }
            let prefix = item.isPlanned ? "" : (open ? "Collapse " : "Expand ")
            var hit = HitRegion(
                Rect(row.x, row.y, max(0, row.width - controlsWidth), row.height).clipped(to: viewport),
                .activityItem, item.node.id,
                accessibility: .init(label: prefix + item.title + " · " + item.statusTitle))
            if item.isPlanned {
                hit.accessibility.role = .staticText
                hit.accessibility.only = true
            } else {
                hit.accessibility.expanded = open
            }
            if item.status == .operation(.complete), !detail.isEmpty { hit.accessibility.help = detail }
            list.hits.append(hit)
            if !item.isPlanned {
                ChatPinLayout.controls(item.node, in: row, viewport: viewport, into: &list)
            }
            y += 34
            guard open else { continue }
            let bodyX = row.x + 30
            list.commands.append(
                .rounded(Rect(bodyX - 4, y - 2, width + 8, item.bodyHeight(width: width)), 6, .panel))
            if item.action != nil {
                let rawWidth = min(width, 64)
                let rawX = bodyX + width - rawWidth
                list.text("Raw JSON", rawX, y + 4, rawWidth, size: 10, ink: .muted)
                list.hits.append(
                    HitRegion(
                        Rect(rawX, y, rawWidth, 24).clipped(to: viewport),
                        .actionRaw, item.node.id, accessibility: .init(label: "Open raw action JSON")))
                y += 24
            }
            for detail in item.rows {
                list.text(
                    detail.title, bodyX + 4, y + 5, width * 0.58, size: 11,
                    ink: detail.resourceID == nil ? .muted : .accent)
                list.text(
                    detail.detail, bodyX + width * 0.6, y + 5, width * 0.4, size: 10, ink: .muted)
                if let id = detail.resourceID {
                    list.hits.append(
                        HitRegion(
                            Rect(bodyX, y, width, 32).clipped(to: viewport), .actionResource, id,
                            accessibility: .init(label: "Open " + detail.title)))
                }
                y += 32
            }
            if !item.text.isEmpty {
                let h =
                    item.code
                    ? SourceTextLayout(item.text).height
                    : MarkdownRenderer.height(markdown: item.text, width: width)
                let body = Rect(bodyX, y, width, h), visible = body.clipped(to: viewport),
                    first = list.textDocuments.count
                if let operationID = item.operationID, visible.height > 0,
                    item.status == .operation(.running)
                {
                    if list.terminalViewports == nil { list.terminalViewports = [] }
                    list.terminalViewports?.append(
                        TerminalViewport(
                            operationID, in: Rect(bodyX, viewport.y, width, viewport.height),
                            priority: 1))
                }
                if item.code {
                    SourceTextRenderer().draw(
                        text: item.text, path: nil, in: visible, scroll: visible.y - body.y,
                        lineNumbers: false, into: &list)
                } else {
                    MarkdownRenderer().draw(
                        markdown: item.text, in: visible, scroll: visible.y - body.y, into: &list)
                }
                for document in list.textDocuments.suffix(from: first) {
                    for var line in document.lines {
                        line.start += textOffset
                        selection.lines.append(line)
                    }
                }
                list.textDocuments.removeSubrange(first...)
                textOffset +=
                    (item.code
                    ? SourceTextLayout(item.text).text
                    : MarkdownRenderer.selectableText(markdown: item.text, width: width)).utf16
                    .count + 1
                y += h
            }
            y += 8
        }
    }
}
