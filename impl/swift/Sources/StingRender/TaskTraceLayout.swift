import OneShotUI
import Foundation
import StingProtocol

/// A waterfall of recorded operation lifetimes. Hatching is only used for
/// measured agent_send waits, never inferred provider queues or animation time.
public enum TaskTraceLayout {
    public static let rowHeight = 34.0, headerHeight = 38.0, footerHeight = 28.0
    public struct Entry: Sendable {
        public let message: TubeMessage
        public let title: String
        public let start, end: Date
        public let tokens: Int?
        public let children: [Entry]
        public var duration: Double { max(0, end.timeIntervalSince(start)) }
        public var isWaiting: Bool { title.hasPrefix("Waiting for ") }
    }
    public struct Span: Sendable {
        public let start, end: Date
        public let category: Int
        public let waiting: Bool
    }
    public static func entries(graph: AgentTubeGraph, index: WorkspaceIndex, now: Date) -> [Entry] {
        func entry(_ message: TubeMessage, title: String, children: [Entry] = []) -> Entry {
            let node = index.node(message.resourceID)
            let start = message.communication.createdAt
            let finish =
                node?.communications?.last(where: { $0.kind == .toolResult })?.createdAt ?? node?
                .updatedAt ?? start
            return Entry(
                message: message, title: title, start: start,
                end: message.active ? max(now, start) : max(start, finish),
                tokens: node?.metrics.tokens, children: children)
        }
        return graph.messages.filter { $0.communication.kind == .reply }.map { reply in
            let children = graph.messages.filter {
                $0.communication.kind == .toolCall
                    && index.node($0.resourceID)?.parentID == reply.resourceID
            }.map { call in
                let node = index.node(call.resourceID)
                let target = node?.actionCall?.arguments["resourceID"]?.string.flatMap {
                    index.node($0)?.title
                }
                let title =
                    node?.actionCall?.name == BuiltinAction.agentSend.rawValue
                    ? "Waiting for \(target ?? "agent")"
                    : (BuiltinAction(rawValue: node?.actionCall?.name ?? "")?.title ?? "Tool call")
                return entry(call, title: title)
            }.sorted { $0.start < $1.start }
            return entry(reply, title: reply.communication.source.name, children: children)
        }.sorted { $0.start < $1.start }
    }
    /// Partition a run into disjoint work/wait spans. A parent is not painted as
    /// working underneath a delegated wait; overlapping waits are counted once.
    public static func spans(_ entry: Entry) -> [Span] {
        if entry.isWaiting {
            return [
                Span(
                    start: entry.start, end: entry.end, category: entry.message.category,
                    waiting: true)
            ]
        }
        var result: [Span] = [], cursor = entry.start
        for wait in entry.children.filter(\.isWaiting).sorted(by: { $0.start < $1.start }) {
            let a = max(cursor, max(entry.start, wait.start)), b = min(entry.end, wait.end)
            guard b > a else { continue }
            if a > cursor {
                result.append(
                    Span(start: cursor, end: a, category: entry.message.category, waiting: false))
            }
            result.append(Span(start: a, end: b, category: wait.message.category, waiting: true))
            cursor = b
        }
        if cursor < entry.end {
            result.append(
                Span(
                    start: cursor, end: entry.end, category: entry.message.category, waiting: false)
            )
        }
        return result
    }
    public static func draw(
        graph: AgentTubeGraph, index: WorkspaceIndex, state: CanvasState, in rect: Rect, now: Date,
        into list: inout DisplayList
    ) {
        guard rect.width > 80, rect.height >= 28 else { return }
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        list.commands.append(.line(rect.x + 14, rect.y, rect.x + rect.width - 14, rect.y, 1, .line))
        let all = entries(graph: graph, index: index, now: now)
        let start = all.map(\.start).min() ?? now, end = all.map(\.end).max() ?? now,
            total = max(0.01, end.timeIntervalSince(start))
        let titleWidth = min(280, max(135, rect.width * 0.32)),
            metricsWidth = rect.width > 600 ? 128.0 : 62.0
        let plot = Rect(
            rect.x + titleWidth, rect.y + headerHeight,
            max(0, rect.width - titleWidth - metricsWidth - 28),
            max(0, rect.height - headerHeight - footerHeight))
        let toggle = Rect(rect.x + 14, rect.y + 6, 120, 24)
        list.text(
            state.taskTraceVisible ? "⌄ Waterfall" : "› Waterfall", toggle.x, toggle.y + 3, 120,
            size: 13)
        list.hits.append(
            HitRegion(
                toggle, .taskTracePanel,
                accessibilityLabel: state.taskTraceVisible
                    ? "Collapse timing waterfall" : "Expand timing waterfall"))
        guard state.taskTraceVisible else { return }
        if plot.width > 80 {
            for tick in 0...2 {
                if tick == 1 && plot.width < 180 { continue }
                let x = plot.x + plot.width * Double(tick) / 2
                let label = String(format: "%.1fs", total * Double(tick) / 2)
                let labelRect = Rect(x - (tick == 2 ? 46 : 0), rect.y + 12, 46, 18)
                list.text(label, labelRect.x, labelRect.y, labelRect.width, size: 11, ink: .muted)
                var grid = Ink.line
                grid.a = 0.45
                list.commands.append(.line(x, plot.y, x, plot.y + plot.height, 1, grid))
            }
        }
        let metricsX = rect.x + rect.width - metricsWidth - 10
        list.text("Time", metricsX, rect.y + 12, 55, size: 11, ink: .muted)
        if metricsWidth > 62 {
            list.text("Tokens", metricsX + 68, rect.y + 12, 60, size: 11, ink: .muted)
        }
        var rows: [(Entry, Bool)] = []
        for entry in all {
            rows.append((entry, false))
            if state.taskTraceExpanded.contains(entry.message.id) {
                rows += entry.children.map { ($0, true) }
            }
        }
        func bar(_ span: Span, y: Double) {
            guard plot.width > 0 else { return }
            let left = plot.x + max(0, span.start.timeIntervalSince(start)) / total * plot.width
            let width = max(2, span.end.timeIntervalSince(span.start) / total * plot.width)
            let box = Rect(left, y + 10, width, 14).clipped(to: plot)
            guard box.width > 0, box.height > 0 else { return }
            let color = AgentTubeLayout.ink(span.category)
            if span.waiting {
                // Only the diagonal strokes carry color, as in a conventional
                // waterfall. Solid spans remain immediately distinguishable.
                list.commands.append(.clipRounded(box, 3))
                for i in 0...Int(box.width / 10) + 1 {
                    let x = box.x + Double(i) * 10
                    list.commands.append(.line(x - 9, box.y, x + 5, box.y + box.height, 4, color))
                }
                list.commands.append(.unclip)
            } else {
                list.commands.append(.rounded(box, 3, color))
            }
        }
        if all.isEmpty {
            list.text(
                "Timings appear when the first agent starts.", rect.x + 18, plot.y + 14,
                max(0, rect.width - 36), size: 12, ink: .muted)
        }
        let scroll = min(
            max(0, state.taskTraceScroll), max(0, Double(rows.count) * rowHeight - plot.height))
        for (i, row) in rows.enumerated() {
            let entry = row.0, y = plot.y + Double(i) * rowHeight - scroll
            guard y + rowHeight > plot.y, y < plot.y + plot.height else { continue }
            let hit = Rect(rect.x + 14, y, max(0, rect.width - 28), rowHeight).clipped(
                to: Rect(rect.x + 14, plot.y, max(0, rect.width - 28), plot.height))
            list.commands.append(.clip(hit))
            if state.tubeMap.selectedMessage == entry.message.id {
                list.commands.append(.rounded(hit, 4, .selected))
            }
            list.commands.append(
                .line(hit.x, y + rowHeight, hit.x + hit.width, y + rowHeight, 1, .line))
            let indent = row.1 ? 24.0 : 0, labelX = rect.x + 34 + indent
            // Keep the status at the end of the label column, separate from the
            // agent name, so a long label cannot cover the time axis.
            let statusWidth = row.1 || titleWidth < 210 ? 0.0 : 72.0
            list.text(
                entry.title, labelX, y + 8, max(0, titleWidth - 44 - indent - statusWidth), size: 12
            )
            if !row.1, statusWidth > 0 {
                let status =
                    entry.message.waitingForApproval ? "Approval" : entry.message.statusTitle
                let ink: Ink =
                    entry.message.status == .running
                    ? AgentTubeLayout.ink(entry.message.category) : .muted
                list.commands.append(
                    .rightText(
                        Rect(rect.x + titleWidth - statusWidth - 10, y + 9, statusWidth, 18),
                        status, 10, ink, false))
            }
            list.hits.append(
                HitRegion(
                    hit, .tubeMessage, entry.message.id,
                    accessibilityLabel:
                        "Inspect \(entry.title), \(entry.message.statusTitle), \(String(format:"%.1f seconds",entry.duration))"
                ))
            if !entry.children.isEmpty, !row.1 {
                let toggle = Rect(rect.x + 12, y, 20, rowHeight).clipped(to: hit)
                list.commands.append(
                    .centerText(
                        toggle, state.taskTraceExpanded.contains(entry.message.id) ? "⌄" : "›", 13,
                        .muted, false))
                list.hits.append(
                    HitRegion(
                        toggle, .taskTraceToggle, entry.message.id,
                        accessibilityLabel: "Expand \(entry.title) tool and handoff timings"))
            }
            for span in spans(entry) { bar(span, y: y) }
            list.text(
                String(format: "%.1fs", entry.duration), metricsX, y + 8, 56, size: 12, ink: .muted)
            if metricsWidth > 62 {
                list.text(
                    entry.tokens.map { $0.formatted() } ?? "—", metricsX + 68, y + 8, 58, size: 12,
                    ink: .muted)
            }
            list.commands.append(.unclip)
        }
        list.text(
            "Hatched = waiting for an agent · solid = operation running", rect.x + 14,
            rect.y + rect.height - 20, max(0, rect.width - 28), size: 10, ink: .muted)
    }
}
