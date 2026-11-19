import OneShotUI
import Foundation
import StingProtocol

/// Disclosure state belongs to the view; recorded tool events remain untouched.
public struct ActivityViewState: Sendable, Equatable {
    public var expandedGroups: Set<String> = []
    public var expandedItems: Set<String> = []
    public var graphGroups: Set<String> = []
    public init() {}
}

public struct ActivityPresentation: Sendable {
    public struct Item: Sendable {
        public let node: ResourceNode
        public let action: ActionPresentation?
        public var title: String {
            if case .process(let command) = node.content { return command }
            let command = node.actionCall?.arguments[ActionField.command.rawValue]?.string
            return command ?? action?.title ?? node.title
        }
        public var status: ActionPresentation.Status { action?.status ?? .operation(node.status) }
        public var text: String { action?.text ?? node.output }
        public var code: Bool { action?.code ?? true }
        public var rows: [ActionPresentation.Row] { action?.rows ?? [] }
        public var operationID: String? {
            guard case .object(let fields) = node.actionResult?.content else { return nil }
            return fields[ActionField.operationID.rawValue]?.string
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
    public var id: String { items.first?.node.id ?? "" }
    public init(nodes: [ResourceNode], snapshot: WorkspaceSnapshot) {
        items = nodes.map {
            Item(
                node: $0,
                action: $0.actionCall == nil && $0.actionResult == nil
                    ? nil : ActionPresentation(node: $0, snapshot: snapshot))
        }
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
        if let active = items.last(where: { $0.status == .operation(.running) }) {
            return active.title
        }
        let failures = items.filter { $0.status == .operation(.failed) || $0.status == .declined }
            .count
        let count = "\(items.count) " + (items.count == 1 ? "action" : "actions")
        if failures == items.count {
            return count + (failures == 1 ? " needs" : " need") + " attention"
        }
        if failures > 0 {
            return count + " · \(failures) " + (failures == 1 ? "needs" : "need") + " attention"
        }
        switch status {
        case .operation(.offline): return count + " · offline"
        case .operation(.cancelled): return count + " · stopped"
        case .operation(.idle): return count + " · pending"
        default: return count + " completed"
        }
    }
    public func height(width: Double, state: ActivityViewState) -> Double {
        guard !items.isEmpty else { return 0 }
        guard state.expandedGroups.contains(id) else { return 36 }
        return 36
            + items.reduce(0) { height, item in
                height + 34
                    + (state.expandedItems.contains(item.node.id)
                        ? item.bodyHeight(width: bodyWidth(width, state: state, item: item)) : 0)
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
        max(1, width - indent(item, state: state) - 16)
    }
    public func selectableText(width: Double, state: ActivityViewState) -> String {
        guard state.expandedGroups.contains(id) else { return "" }
        return items.filter { state.expandedItems.contains($0.node.id) && !$0.text.isEmpty }.map {
            item in
            item.code
                ? SourceTextLayout(item.text).text
                : MarkdownRenderer.selectableText(
                    markdown: item.text, width: bodyWidth(width, state: state, item: item))
        }.joined(separator: "\n")
    }
    public func draw(
        in rect: Rect, viewport: Rect, state: ActivityViewState, into list: inout DisplayList
    ) {
        guard !items.isEmpty else { return }
        let expanded = state.expandedGroups.contains(id), graph = state.graphGroups.contains(id)
        let headerStatus = status
        let graphWidth = expanded ? 80.0 : 0, chevronX = rect.x + rect.width - graphWidth - 20
        list.commands.append(.clip(viewport))
        defer { list.commands.append(.unclip) }
        headerStatus.drawIndicator(in: Rect(rect.x + 4, rect.y + 11, 14, 14), into: &list)
        list.text(
            summary, rect.x + 26, rect.y + 8, max(0, chevronX - rect.x - 34), size: 12,
            ink: headerStatus.ink)
        list.commands.append(
            .icon(
                Rect(chevronX, rect.y + 12, 12, 12), expanded ? .chevronDown : .chevronRight, .muted
            ))
        list.hits.append(
            HitRegion(
                Rect(rect.x, rect.y, max(0, rect.width - graphWidth), 36).clipped(to: viewport),
                .activityGroup, id,
                accessibilityLabel: (expanded ? "Collapse" : "Expand") + " activity: " + summary))
        list.hits[list.hits.count - 1].accessibilityExpanded = expanded
        if expanded {
            list.text(
                graph ? "List" : "Graph", rect.x + rect.width - 64, rect.y + 9, 60, size: 11,
                ink: .accent)
            list.hits.append(
                HitRegion(
                    Rect(rect.x + rect.width - 80, rect.y, 80, 36).clipped(to: viewport),
                    .activityGraph, id,
                    accessibilityLabel: graph ? "Show activity list" : "Show activity graph"))
        }
        guard expanded else { return }
        var y = rect.y + 36, textOffset = 0,
            selection = SelectableDocument(
                text: selectableText(width: rect.width, state: state), viewport: viewport, lines: []
            )
        for item in items {
            let left = indent(item, state: state),
                width = bodyWidth(rect.width, state: state, item: item),
                open = state.expandedItems.contains(item.node.id)
            let row = Rect(rect.x + left, y, max(0, rect.width - left), 34)
            if graph {
                list.commands.append(
                    .line(rect.x + left - 12, rect.y + 36, rect.x + left - 12, y + 17, 1, .line))
                list.commands.append(
                    .line(rect.x + left - 12, y + 17, rect.x + left - 2, y + 17, 1, .line))
            }
            list.commands.append(
                .icon(Rect(row.x + 2, y + 11, 12, 12), open ? .chevronDown : .chevronRight, .muted))
            let fullStatus = row.width >= 250, statusWidth = fullStatus ? 166.0 : 78.0
            list.text(
                item.title, row.x + 22, y + 8, max(0, row.width - 30 - statusWidth), size: 12,
                mono: item.code)
            if row.width >= 100 {
                item.status.drawIndicator(
                    in: Rect(row.x + row.width - statusWidth, y + 10, 12, 12), into: &list)
                if fullStatus {
                    list.commands.append(
                        .rightText(
                            Rect(row.x + row.width - 148, y + 9, 82, 16), item.status.title, 10,
                            item.status.ink, false))
                }
            }
            list.hits.append(
                HitRegion(
                    Rect(row.x, row.y, max(0, row.width - 60), row.height).clipped(to: viewport),
                    .activityItem, item.node.id,
                    accessibilityLabel: (open ? "Collapse " : "Expand ") + item.title + " · "
                        + item.status.title))
            list.hits[list.hits.count - 1].accessibilityExpanded = open
            ChatPinLayout.controls(item.node, in: row, viewport: viewport, into: &list)
            y += 34
            guard open else { continue }
            if item.action != nil {
                list.text("Raw JSON", row.x + row.width - 80, y - 4, 76, size: 10, ink: .muted)
                list.hits.append(
                    HitRegion(
                        Rect(row.x + row.width - 88, y - 6, 88, 26).clipped(to: viewport),
                        .actionRaw, item.node.id, accessibilityLabel: "Open raw action JSON"))
                y += 24
            }
            for detail in item.rows {
                list.text(
                    detail.title, row.x + 4, y + 5, width * 0.58, size: 11,
                    ink: detail.resourceID == nil ? .muted : .accent)
                list.text(
                    detail.detail, row.x + width * 0.6, y + 5, width * 0.4, size: 10, ink: .muted)
                if let id = detail.resourceID {
                    list.hits.append(
                        HitRegion(
                            Rect(row.x, y, width, 32).clipped(to: viewport), .actionResource, id,
                            accessibilityLabel: "Open " + detail.title))
                }
                y += 32
            }
            if !item.text.isEmpty {
                let h =
                    item.code
                    ? SourceTextLayout(item.text).height
                    : MarkdownRenderer.height(markdown: item.text, width: width)
                let body = Rect(row.x, y, width, h), visible = body.clipped(to: viewport),
                    first = list.textDocuments.count
                if let operationID = item.operationID, visible.height > 0,
                    item.status == .operation(.running)
                {
                    if list.terminalViewports == nil { list.terminalViewports = [] }
                    list.terminalViewports?.append(
                        TerminalViewport(
                            operationID, in: Rect(row.x, viewport.y, width, viewport.height),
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
        if !selection.text.isEmpty { list.textDocuments.append(selection) }
    }
}
