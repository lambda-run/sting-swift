import OneShotUI
import Foundation
import StingProtocol

public enum AgentTubeInspector {
    private static func taskLinks(_ node: ResourceNode, index: WorkspaceIndex) -> [(String, String)]
    {
        guard let task = node.task else { return [] }
        var links = task.contextIDs.compactMap { id -> (String, String)? in
            index.node(id).map { ("Input: " + $0.title, id) }
        }
        if let id = task.activeOperationID, let reply = index.node(id) {
            links.append(
                (
                    reply.status == .running
                        ? "Open live coordinator response" : "Open coordinator response", id
                ))
        }
        return links
    }
    private static func taskLinkHeight(_ node: ResourceNode, index: WorkspaceIndex) -> Double {
        Double(taskLinks(node, index: index).count) * 34 + 8
    }
    public static func drawTask(
        _ node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double,
        into list: inout DisplayList
    ) {
        let index = WorkspaceIndex(snapshot), inset = taskLinkHeight(node, index: index)
        var layout = MarkdownLayout(taskMarkdown(node, snapshot: snapshot), width: rect.width)
        for i in layout.rows.indices { layout.rows[i].y += inset }
        for i in layout.codeBlocks.indices { layout.codeBlocks[i].y += inset }
        for i in layout.formulas.indices { layout.formulas[i].y += inset }
        for i in layout.decorations.indices { layout.decorations[i].rect.y += inset }
        for i in layout.media.indices { layout.media[i].y += inset }
        for i in layout.svgBlocks.indices { layout.svgBlocks[i].y += inset }
        layout.height += inset
        MarkdownRenderer().draw(layout: layout, in: rect, scroll: scroll, into: &list)
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        for (i, link) in taskLinks(node, index: index).enumerated() {
            let y = rect.y + 6 + Double(i) * 34 - scroll
            guard y + 30 > rect.y, y < rect.y + rect.height else { continue }
            let box = Rect(rect.x + 18, y, max(0, rect.width - 36), 28).clipped(to: rect)
            list.commands.append(.rounded(box, 5, .raised))
            list.text(link.0, rect.x + 28, y + 6, max(0, rect.width - 56), size: 11, ink: .accent)
            list.hits.append(HitRegion(box, .tubeOpenResource, link.1, accessibility: .init(label: link.0)))
        }
    }
    public static func taskMarkdown(_ node: ResourceNode, snapshot: WorkspaceSnapshot) -> String {
        guard let task = node.task else { return "Task no longer available." }
        let index = WorkspaceIndex(snapshot)
        let roster = task.agents.sorted { $0.value.rawValue < $1.value.rawValue }.map { id, role in
            "- **\(index.node(id)?.title ?? role.title)**: \(role.purpose)"
        }.joined(separator: "\n")
        let reply = index.node(task.activeOperationID)
        let result =
            reply.map { ($0.content.text.isEmpty ? $0.output : $0.content.text) }
            ?? "The team is starting."
        return
            "# Task\n\n\(task.objective)\n\n**\(AgentTask.status(of:node,snapshot:snapshot,index:index))**\n\n## Team\n\n\(roster)\n\n## Latest outcome\n\n\(result.isEmpty ? "Work is in progress. Select a station to inspect its live activity.":result)"
    }
    public static func scrollOffset(
        _ proposed: Double, inspection: TubeInspection, graph: AgentTubeGraph,
        index: WorkspaceIndex, snapshot: WorkspaceSnapshot? = nil, in rect: Rect
    ) -> Double {
        let height: Double, available: Double
        switch inspection.selection {
        case .task(let id):
            height =
                index.node(id).map {
                    MarkdownLayout(
                        taskMarkdown($0, snapshot: snapshot ?? WorkspaceSnapshot(nodes: [$0])),
                        width: rect.width
                    ).height + taskLinkHeight($0, index: index)
                } ?? 0
            available = rect.height
        case .station(let id):
            height =
                Double(
                    graph.messages.filter {
                        $0.communication.source.id == id || $0.communication.destination.id == id
                    }.count) * 68
            available = max(0, rect.height - 185)
        case .route(let id):
            height = Double(graph.messages.filter { $0.routeID == id }.count) * 68
            available = max(0, rect.height - 78)
        case .message(let id):
            let resource = graph.message(id)?.resourceID ?? inspection.resourceID
            height =
                index.node(resource).map { MarkdownLayout(body($0, message: graph.message(id), snapshot: snapshot), width: rect.width).height } ?? 0
            available = max(0, rect.height - 132)
        }
        return min(max(0, proposed), max(0, height - available))
    }
    private static func body(_ node: ResourceNode, message: TubeMessage?, snapshot: WorkspaceSnapshot?) -> String {
        var body = node.content.text
        if let call = node.actionCall {
            let data = (try? WireCodec.encoder().encode(call.arguments)) ?? Data()
            body =
                "### Tool\n\(call.name)\n\n### Arguments\n```json\n\(String(decoding:data,as:UTF8.self))\n```"
            if let result = node.actionResult {
                let data = (try? WireCodec.encoder().encode(result.content)) ?? Data()
                body += "\n\n### Result\n```json\n\(String(decoding:data,as:UTF8.self))\n```"
                if let failure = result.failure { body += "\n\nOutcome: \(failure.rawValue)" }
            } else {
                body += "\n\nResult not yet available."
            }
        }
        if !node.output.isEmpty, node.actionCall == nil {
            body += "\n\n### Execution details\n" + node.output
        }
        if let snapshot {
            let queue = snapshot.messageQueue ?? []
            let id = message?.communication.deliveryID
            if let id, let delivery = queue.first(where: { $0.id == id }) { body = delivery.text }
            let ids = node.agentJoin?.deliveries ?? id.map { [$0] } ?? []
            for handle in ids {
                guard let delivery = queue.first(where: { $0.id == handle }), let record = delivery.handoff else {
                    body += "\n\nDelivery \(handle)"
                    continue
                }
                body += "\n\n**\(record.destination.name)** · \(delivery.label)\n\nOperation \(handle)"
                if delivery.resultID == nil, !delivery.status.isTerminal {
                    let predecessor = queue.prefix { $0.id != handle }.last {
                        $0.handoff?.destination.resourceID == record.destination.resourceID && !$0.status.isTerminal
                    }
                    let active = snapshot.nodes.last { node in
                        node.status == .running && node.communications?.contains {
                            $0.kind == .reply && $0.source.resourceID == record.destination.resourceID
                        } == true
                    }
                    if let blocker = predecessor?.resultID ?? predecessor?.id ?? active?.id {
                        body += "\n\nWaiting for \(blocker)"
                    }
                }
                if let detail = delivery.detail { body += "\n\n" + detail }
            }
        }
        if let blocker = message?.communication.mailboxBlockerID {
            body += "\n\nMailbox blocker at dispatch: " + blocker
        }
        if body.count > 65_536 {
            body =
                String(body.prefix(65_536))
                + "\n\nPreview truncated. Open the original resource for the full record."
        }
        return body
    }
    public static func draw(
        _ inspection: TubeInspection, graph: AgentTubeGraph, snapshot: WorkspaceSnapshot,
        index: WorkspaceIndex,
        in rect: Rect, scroll: Double, into list: inout DisplayList
    ) {
        let x = rect.x + 16, width = max(0, rect.width - 32)
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        func open(_ resourceID: String?, y: Double, offset: Double = 0, label: String = "Open original resource") {
            guard let resourceID, index.node(resourceID) != nil else { return }
            let target = Rect(x + offset, y, min(180, max(0, width - offset)), 30).clipped(to: rect)
            guard target.width > 0, target.height > 0 else { return }
            list.commands.append(.rounded(target, 6, .raised))
            list.commands.append(.centerText(target, label, 11, .text, false))
            list.hits.append(
                HitRegion(
                    target, .tubeOpenResource, resourceID,
                    accessibility: .init(label: label)))
        }
        func rows(_ messages: [TubeMessage], top: Double) {
            list.commands.append(.clip(Rect(x, top, width, max(0, rect.y + rect.height - top))))
            defer { list.commands.append(.unclip) }
            for (i, message) in messages.reversed().enumerated() {
                let y = top + Double(i) * 68 - scroll
                guard y + 64 >= top, y < rect.y + rect.height else { continue }
                let target = Rect(x, y, width, 62).clipped(
                    to: Rect(x, top, width, max(0, rect.y + rect.height - top)))
                guard target.width > 0, target.height > 0 else { continue }
                list.commands.append(.rounded(target, 7, message.active ? .selected : .raised))
                list.text(
                    message.communication.source.name + " → "
                        + message.communication.destination.name, x + 10, y + 7, max(0, width - 20),
                    size: 11)
                list.text(
                    message.communication.kind.title + " · " + message.statusTitle, x + 10, y + 25,
                    max(0, width - 20), size: 10, ink: .muted)
                list.text(
                    message.preview, x + 10, y + 41, max(0, width - 20), size: 10, ink: .muted)
                list.hits.append(
                    HitRegion(
                        target, .tubeMessage, message.id,
                        accessibility: .init(label:
                            "Inspect \(message.communication.kind.title), \(message.communication.source.name) to \(message.communication.destination.name), \(message.statusTitle)")
                    ))
            }
        }
        switch inspection.selection {
        case .task(let id):
            guard let node = index.node(id) else { return }
            drawTask(node, snapshot: snapshot, in: rect, scroll: scroll, into: &list)
        case .station(let id):
            let station = graph.station(id) ?? inspection.endpoint.map { TubeStation(endpoint: $0) }
            guard let station else {
                list.text("This station is no longer available.", x, rect.y + 16, width)
                return
            }
            list.text(station.endpoint.name, x, rect.y + 12, width, size: 16)
            list.text(
                station.endpoint.kind.rawValue.capitalized + " · " + station.statusTitle, x,
                rect.y + 40, width, size: 11, ink: .muted)
            let node = index.node(station.endpoint.resourceID)
            let owners = index.ancestors(of: station.endpoint.resourceID).map(\.title).joined(
                separator: " / ")
            list.text(
                owners.isEmpty ? "Workspace ownership" : owners, x, rect.y + 63, width, size: 10,
                ink: .muted)
            if let provider = station.endpoint.providerID {
                list.text("Connection: " + LocalModel.providerTitle(provider), x, rect.y + 83, width, size: 11)
            }
            open(node?.id, y: rect.y + 109)
            let messages = graph.messages.filter {
                $0.communication.source.id == id || $0.communication.destination.id == id
            }
            list.text(
                "Recorded activity · \(messages.count) in recent window", x, rect.y + 155, width,
                size: 12)
            rows(messages, top: rect.y + 185)
        case .route(let id):
            let messages = graph.messages.filter { $0.routeID == id }
            list.text("Communication route", x, rect.y + 12, width, size: 16)
            list.text(
                "\(messages.count) recorded events · newest first", x, rect.y + 43, width, size: 11,
                ink: .muted)
            rows(messages, top: rect.y + 78)
        case .message(let id):
            let resource = graph.message(id)?.resourceID ?? inspection.resourceID
            let node = index.node(resource)
            let communication =
                graph.message(id)?.communication ?? inspection.communication
                ?? node?.communications?.first(where: { $0.id == id })
            guard let node, let communication else {
                list.text("This recorded resource was removed.", x, rect.y + 16, width)
                return
            }
            let status = graph.message(id)?.statusTitle ?? node.status.rawValue.capitalized
            list.text(
                communication.source.name + " → " + communication.destination.name, x, rect.y + 12,
                width, size: 14)
            list.text(
                communication.kind.title + " · " + status, x, rect.y + 39, width, size: 11,
                ink: .muted)
            list.text(
                communication.createdAt.formatted(date: .abbreviated, time: .standard), x,
                rect.y + 61, width, size: 10, ink: .muted)
            open(node.id, y: rect.y + 84)
            if let blocker = communication.mailboxBlockerID {
                let resource = index.node(blocker)?.id
                    ?? snapshot.messageQueue?.first(where: { $0.id == blocker })?.resultID
                open(resource, y: rect.y + 84, offset: 188, label: "Open mailbox blocker")
            }
            MarkdownRenderer().draw(
                markdown: body(node, message: graph.message(id), snapshot: snapshot),
                in: Rect(rect.x, rect.y + 132, rect.width, max(0, rect.height - 132)),
                scroll: scroll, into: &list)
        }
    }
}
