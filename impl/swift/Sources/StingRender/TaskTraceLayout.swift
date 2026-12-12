import OneShotUI
import Foundation
import StingProtocol

/// Adapts recorded operations and delegation waits to OneShotUI’s trace tree.
public enum TaskTraceLayout {
    public struct Entry: Sendable {
        public let message: TubeMessage
        public let title: String
        public let start, end: Date
        public let tokens: Int?
        public let children: [Entry]
        public var duration: Double { max(0, end.timeIntervalSince(start)) }
        public let isWaiting: Bool
    }
    public struct Span: Sendable {
        public let start, end: Date
        public let category: Int
        public let waiting: Bool
    }
    public static func entries(graph: AgentTubeGraph, index: WorkspaceIndex, now: Date) -> [Entry] {
        func entry(_ message: TubeMessage, title: String, children: [Entry] = [], waiting: Bool = false) -> Entry {
            let node = index.node(message.resourceID)
            let join = node?.agentJoin
            let mailbox = message.communication.deliveryID != nil
            let start = join?.openedAt ?? message.communication.createdAt
            let finish =
                node?.communications?.last(where: { $0.kind == .toolResult })?.createdAt ?? node?
                .updatedAt ?? start
            return Entry(
                message: message, title: title, start: start,
                end: max(start, mailbox ? (message.mailboxEndedAt ?? now) : join?.settledAt ?? (message.active ? now : finish)),
                tokens: mailbox ? nil : node?.metrics.tokens, children: children, isWaiting: waiting)
        }
        let replies = graph.messages.filter { $0.communication.kind == .reply }
        let replyIDs = Set(replies.map(\.resourceID))
        var calls: [String: [Entry]] = [:], orphaned: [Entry] = []
        for call in graph.messages where call.communication.kind == .toolCall || call.communication.deliveryID != nil {
            let node = index.node(call.resourceID)
            let name = node?.actionCall?.name ?? call.communication.destination.name
            let target = node?.actionCall?.arguments["resourceID"]?.string.flatMap { index.node($0)?.title }
            let mailbox = call.communication.deliveryID != nil
            let action = BuiltinAction.resolve(name)
            let waiting = !mailbox && (node?.agentJoin != nil || action == .agentSend)
            let title: String
            if mailbox { title = call.communication.destination.name + " mailbox" }
            else if action == .agentSend { title = "Waiting for " + (target ?? "agent") }
            else { title = action?.title ?? name }
            let item = entry(call, title: title, waiting: waiting)
            let owner = mailbox ? call.communication.originOperationID : node?.parentID
            if let parent = owner, replyIDs.contains(parent) {
                calls[parent, default: []].append(item)
            } else {
                orphaned.append(item)
            }
        }
        let runs = replies.map { reply in
            entry(reply, title: reply.communication.source.name,
                  children: (calls[reply.resourceID] ?? []).sorted { $0.start < $1.start })
        }
        return (runs + orphaned).sorted { $0.start < $1.start }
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
    static func project(_ graph: AgentTubeGraph, index: WorkspaceIndex, now: Date) -> UITraceWaterfall? {
        let roots = entries(graph: graph, index: index, now: now)
        let operations = roots.flatMap { [$0] + $0.children }.sorted { $0.start < $1.start }
        guard let start = operations.first?.start else { return nil }
        let workspaceHistory = graph.taskID == nil
        var replyIDs: [String: String] = [:]
        for run in roots where run.message.communication.kind == .reply {
            replyIDs[run.message.resourceID] = run.message.id
        }
        let displayOrder = workspaceHistory ? roots.reversed().flatMap { [$0] + $0.children } : operations
        let rows = displayOrder.map { item in
            let msg = item.message
            let isRun = msg.communication.kind == .reply
            let caller = isRun || msg.communication.deliveryID != nil ? msg.communication.originOperationID : index.node(msg.resourceID)?.parentID
            var details = isRun || msg.active || msg.status == .failed ? [msg.statusTitle] : []
            let toolCount = item.children.filter { $0.message.communication.kind == .toolCall }.count
            if toolCount > 0 { details.append("\(toolCount) tool calls") }
            if isRun, let first = index.node(msg.resourceID)?.firstOutputAt {
                details.append(String(format: "%.0f ms to first text", max(0, first.timeIntervalSince(item.start)) * 1000))
            }
            if !item.children.isEmpty {
                let waited = spans(item).filter(\.waiting).reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
                if waited > 0 { details.append(String(format: "%.1fs delegated", waited)) }
            }
            if let tokens = item.tokens { details.append("\(MetricFormatting.count(tokens)) tokens") }
            return UITraceSpan(
                msg.id, item.title, parent: caller.flatMap { replyIDs[$0] }, kind: isRun ? .agent : .tool,
                start: item.start.timeIntervalSince(start), duration: max(0.001, item.duration),
                meta: details.joined(separator: " · "), tokens: max(0, item.tokens ?? 0),
                error: msg.status == .failed ? msg.preview : nil, cancelled: msg.status == .cancelled,
                open: msg.active)
        }
        let firstOutputs: [UITraceAnnotation] = workspaceHistory ? [] : roots.compactMap { run in
            guard run.message.communication.kind == .reply, let at = index.node(run.message.resourceID)?.firstOutputAt else { return nil }
            return UITraceAnnotation(run.message.id, "First text", at: max(0, at.timeIntervalSince(start)),
                                     detail: run.message.communication.source.name)
        }
        let status = graph.taskID.flatMap { index.node($0)?.status }
        guard var model = try? UITraceWaterfall(
            spans: rows, total: rows.map { $0.start + $0.duration }.max(), annotations: firstOutputs,
            title: workspaceHistory ? "Recent runs" : "Execution trace",
            subtitle: workspaceHistory ? "Newest first" : "Agent runs and tool calls",
            live: rows.contains(where: \.open) || status == .running,
            outcome: workspaceHistory ? .history : (status == .cancelled ? .cancelled : (status == .failed ? .failed : .complete))
        ) else { return nil }
        model.showsStatistics = false
        model.showsSelectionDetail = false
        let timestamp = now.timeIntervalSinceReferenceDate
        model.seek(to: model.isLive ? now.timeIntervalSince(start) : model.total, at: timestamp)
        if model.isLive { model.resume(at: timestamp) }
        return model
    }

    public static func initiallyCollapsed(_ graph: AgentTubeGraph?) -> Set<String> {
        guard let graph, graph.taskID == nil, let trace = graph.trace else { return [] }
        return Set(trace.entries.enumerated().compactMap { i, entry in
            entry.end > i + 1 && !entry.span.open ? entry.span.id : nil
        })
    }

    public static func presentation(_ graph: AgentTubeGraph, state: CanvasState, now: Date) -> UITraceWaterfall? {
        guard var trace = graph.trace else { return nil }
        for id in state.taskTraceCollapsed { trace.toggle(id) }
        trace.select(graph.traceSpanID(for: state.tubeMap.selectedMessage))
        trace.advance(at: now.timeIntervalSinceReferenceDate)
        return trace
    }

    public static func draw(
        graph: AgentTubeGraph, state: CanvasState, in rect: Rect, now: Date, into list: inout DisplayList
    ) {
        guard let trace = presentation(graph, state: state, now: now) else {
            list.text("No recorded agent runs or tool calls.", rect.x + 12, rect.y + 14,
                      max(0, rect.width - 24), size: 12, ink: .muted)
            return
        }
        let first = list.hits.count
        trace.draw(id: "trace", in: rect, at: state.animationTime, scroll: state.taskTraceScroll,
                   horizontal: state.taskTraceHorizontal, reducedMotion: state.reduceMotion, into: &list)
        let names = Dictionary(uniqueKeysWithValues: trace.entries.map { ($0.span.id, $0.span.name + ", " + $0.span.meta) })
        let controls = list.hits[first...]
        list.hits.removeSubrange(first...)
        for control in controls {
            let toggle = control.value.hasPrefix("trace.toggle.")
            let prefix = toggle ? "trace.toggle." : control.value.hasPrefix("trace.event.") ? "trace.event." : "trace.row."
            guard control.value.hasPrefix(prefix) else { continue }
            let id = String(control.value.dropFirst(prefix.count))
            let label = toggle ? (state.taskTraceCollapsed.contains(id) ? "Expand " : "Collapse ") : "Inspect "
            list.hits.append(HitRegion(control.rect, toggle ? .taskTraceToggle : .tubeMessage, id,
                                       accessibility: .init(label: label + (names[id] ?? id))))
        }
    }
}
