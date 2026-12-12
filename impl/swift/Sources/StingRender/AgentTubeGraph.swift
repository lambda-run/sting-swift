import Foundation
import OneShotUI
import StingProtocol

public enum NavigationPresentation: String, Codable, CaseIterable, Sendable {
    case tree, openViews, tube
    public var title: String {
        switch self {
        case .tree: "Workspaces"
        case .openViews: "Open views"
        case .tube: "Tasks"
        }
    }
}

public struct TubeMessage: Sendable, Identifiable {
    public let communication: AgentCommunication
    public let resourceID: String
    public let status: NodeStatus
    public let waitingForApproval: Bool
    public let preview: String
    public var workstream: Int? = nil
    public var mailboxEndedAt: Date?
    public var auxiliary = false
    public var id: String { communication.id }
    public var active: Bool { status == .running }
    public var routeID: String {
        [communication.source.id, communication.destination.id].sorted().joined(separator: "→")
            + "/" + String(category)
    }
    public var category: Int {
        if let workstream { return workstream }
        return switch communication.kind {
        case .prompt, .reply: 0
        case .toolCall, .toolResult: 1
        case .handoff: 2
        }
    }
    public var statusTitle: String {
        if communication.deliveryID != nil, active { return "Queued" }
        return waitingForApproval ? "Waiting for approval" : status.rawValue.capitalized
    }
}

public struct TubeStation: Sendable, Identifiable {
    public var endpoint: AgentEndpoint
    public var status: NodeStatus = .idle
    public var waitingForApproval = false
    public var role: AgentTask.Role?
    public init(
        endpoint: AgentEndpoint, status: NodeStatus = .idle, waitingForApproval: Bool = false,
        role: AgentTask.Role? = nil
    ) {
        self.endpoint = endpoint
        self.status = status
        self.waitingForApproval = waitingForApproval
        self.role = role
    }
    public var id: String { endpoint.id }
    public var statusTitle: String {
        waitingForApproval ? "Waiting for approval" : status.rawValue.capitalized
    }
}

public struct TubeInspection: Equatable, Sendable {
    public enum Selection: Equatable, Sendable {
        case station(String)
        case message(String)
        case route(String)
        case task(String)
    }
    public var paneID: String
    public var workspaceID: String
    public var selection: Selection
    public var resourceID: String?
    public var communication: AgentCommunication?
    public var endpoint: AgentEndpoint?
    public init(
        paneID: String, workspaceID: String, selection: Selection, resourceID: String? = nil,
        communication: AgentCommunication? = nil, endpoint: AgentEndpoint? = nil
    ) {
        self.paneID = paneID
        self.workspaceID = workspaceID
        self.selection = selection
        self.resourceID = resourceID
        self.communication = communication
        self.endpoint = endpoint
    }
}

/// A bounded projection of recorded traffic, never a simulation or an inferred @mention.
public struct AgentTubeGraph: Sendable {
    public var workspaceID: String
    public var taskID: String?
    public var scopeID: String { taskID ?? workspaceID }
    public var stations: [TubeStation]
    public var messages: [TubeMessage]
    public private(set) var trace: UITraceWaterfall?
    private var traceSpanIDs: [String: String] = [:]
    public func traceSpanID(for message: String?) -> String? {
        message.flatMap { traceSpanIDs[$0] }
    }
    public var totalCount: Int
    public static let recentLimit = 200
    public init(
        workspaceID: String = "", taskID: String? = nil, stations: [TubeStation] = [],
        messages: [TubeMessage] = [], totalCount: Int = 0
    ) {
        self.workspaceID = workspaceID
        self.stations = stations
        self.messages = messages
        self.totalCount = totalCount
        self.taskID = taskID
    }
    public var hasRunningActivity: Bool { messages.contains(where: \.active) }
    public func station(_ id: String) -> TubeStation? { stations.first { $0.id == id } }
    public func message(_ id: String) -> TubeMessage? { messages.first { $0.id == id } }

    private static func workstream(for role: AgentTask.Role?) -> Int {
        switch role {
        case .reviewer: 2
        case .builder: 1
        case .coordinator, nil: 0
        }
    }

    public static func projectTasks(_ snapshot: WorkspaceSnapshot, index: WorkspaceIndex,
                                    includeWorkspaceActivity: Bool = false)
        -> [String: Self]
    {
        let roots = snapshot.nodes.filter { $0.task != nil }
        guard includeWorkspaceActivity || !roots.isEmpty else { return [:] }
        var nodesByTask: [String: [ResourceNode]] = [:], standalone: [ResourceNode] = []
        for node in snapshot.nodes {
            if let owner = AgentTask.owner(of: node.id, index: index) {
                nodesByTask[owner.id, default: []].append(node)
            } else if includeWorkspaceActivity, node.content.kind == .agent || node.content.kind == .message || node.actionCall != nil || node.communications != nil {
                standalone.append(node)
            }
        }
        var result = standalone.isEmpty ? [:] : project(snapshot, index: index, taskID: nil, nodes: standalone)
            .filter { index.node($0.key)?.content.kind == .workspace }
        for root in roots {
            let workspace = AgentTraffic.workspace(for: root.id, index: index)
            result[root.id] =
                project(snapshot, index: index, taskID: root.id, nodes: nodesByTask[root.id] ?? [])[workspace]
                ?? Self(workspaceID: workspace, taskID: root.id)
        }
        return result
    }
    public static func project(
        _ snapshot: WorkspaceSnapshot, index: WorkspaceIndex, taskID: String? = nil
    ) -> [String: Self] {
        let nodes = taskID.map { task in
            snapshot.nodes.filter { AgentTask.owner(of: $0.id, index: index)?.id == task }
        } ?? snapshot.nodes
        return project(snapshot, index: index, taskID: taskID, nodes: nodes)
    }
    private static func project(
        _ snapshot: WorkspaceSnapshot, index: WorkspaceIndex, taskID: String?, nodes: [ResourceNode]
    ) -> [String: Self] {
        var buckets: [String: [TubeMessage]] = [:], available: [String: [TubeStation]] = [:]
        let requests = Set(
            (snapshot.hostRequests ?? []).compactMap { request -> String? in
                if case .approval = request.kind { return request.operationID }
                return nil
            })
        var legacyAgents: [String: AgentCommunication] = [:]
        // Older replies have an actual provider transcript. Plain assistant text alone
        // is not evidence of a model run, and is deliberately not treated as traffic.
        for node in nodes
        where node.communications == nil && node.modelTurns?.isEmpty == false {
            guard case .message(.assistant, _) = node.content,
                let parent = index.node(node.parentID),
                case .message(.user, _) = parent.content
            else { continue }
            let workspace = AgentTraffic.workspace(for: node.id, index: index)
            let agent = AgentTraffic.agent(
                for: parent.id, providerID: node.title, snapshot: snapshot, index: index)
            let person = AgentTraffic.person(workspaceID: workspace)
            legacyAgents[node.id] = AgentCommunication(
                id: node.id + ":reply", source: agent, destination: person, kind: .reply,
                createdAt: node.createdAt, rootOperationID: node.id)
        }
        var seen = Set<String>()
        for node in nodes {
            let workspace = AgentTraffic.workspace(for: node.id, index: index)
            if case .agent(let provider) = node.content {
                available[workspace, default: []].append(
                    TubeStation(
                        endpoint: AgentTraffic.agent(
                            for: node.id, providerID: provider, snapshot: snapshot, index: index),
                        role: taskID.flatMap { index.node($0)?.task?.agents[node.id] }))
            }
            var records = node.communications ?? []
            if records.isEmpty, let reply = legacyAgents[node.id] { records = [reply] }
            if records.isEmpty,
                let child = index.children(of: node.id).first(where: { legacyAgents[$0.id] != nil }
                ), let reply = legacyAgents[child.id]
            {
                records = [
                    AgentCommunication(
                        id: node.id + ":prompt", source: reply.destination,
                        destination: reply.source, kind: .prompt, createdAt: node.createdAt,
                        rootOperationID: reply.rootOperationID)
                ]
            }
            if records.isEmpty, let call = node.actionCall,
                let reply = index.node(node.parentID)?.communications?.first(where: {
                    $0.kind == .reply
                }) ?? node.parentID.flatMap({ legacyAgents[$0] })
            {
                let tool = AgentTraffic.tool(node, workspaceID: workspace)
                records = [
                    AgentCommunication(
                        id: node.id + ":call", source: reply.source, destination: tool,
                        kind: .toolCall, createdAt: node.createdAt,
                        rootOperationID: reply.rootOperationID)
                ]
                if node.actionResult != nil {
                    records.append(
                        AgentCommunication(
                            id: node.id + ":result", source: tool, destination: reply.source,
                            kind: .toolResult, createdAt: node.updatedAt,
                            rootOperationID: reply.rootOperationID))
                }
                _ = call
            }
            for record in records where seen.insert(record.id).inserted {
                let status: NodeStatus =
                    [.prompt, .handoff].contains(record.kind) ? .complete : node.status
                let waiting =
                    status == .running
                    && (requests.contains(node.id) || node.parentID.map(requests.contains) == true)
                let preview: String
                if record.kind == .toolCall, let call = node.actionCall {
                    preview = call.name
                } else if record.kind == .toolResult {
                    preview =
                        node.actionResult?.isError == true ? node.output : "Tool result recorded"
                } else {
                    preview = node.content.text.isEmpty ? node.output : node.content.text
                }
                var message = TubeMessage(
                    communication: record, resourceID: node.id, status: status,
                    waitingForApproval: waiting,
                    preview: String(preview.prefix(140)).replacingOccurrences(of: "\n", with: " "))
                if record.deliveryID != nil { message.mailboxEndedAt = node.createdAt }
                if let taskID, let task = index.node(taskID)?.task {
                    var rank = max(
                        workstream(for: task.agents[record.source.resourceID]),
                        workstream(for: task.agents[record.destination.resourceID]))
                    if let name = node.actionCall?.name, let action = BuiltinAction.resolve(name), [.agentSend, .agentDelegate].contains(action) {
                        message.auxiliary = true
                        if let target = node.actionCall?.arguments["resourceID"]?.string,
                            let role = task.agents[target]
                        {
                            rank = max(rank, workstream(for: role))
                        }
                    }
                    message.workstream = rank
                }
                buckets[workspace, default: []].append(message)
            }
        }
        let scopedAgents = Set(nodes.lazy.filter { $0.content.kind == .agent }.map(\.id))
        for entry in snapshot.messageQueue ?? [] {
            guard let record = entry.handoff, scopedAgents.contains(record.destination.resourceID),
                  entry.resultID == nil, seen.insert(record.id).inserted else { continue }
            let workspace = AgentTraffic.workspace(for: record.destination.resourceID, index: index)
            let status: NodeStatus = entry.status == .failed ? .failed : entry.status == .cancelled ? .cancelled : .running
            var message = TubeMessage(communication: record, resourceID: record.destination.resourceID,
                status: status, waitingForApproval: false, preview: String((entry.detail ?? entry.text).prefix(140)))
            if entry.status.isTerminal { message.mailboxEndedAt = entry.updatedAt }
            if let team = taskID.flatMap({ index.node($0)?.task }) {
                message.workstream = max(
                    workstream(for: team.agents[record.destination.resourceID]),
                    workstream(for: team.agents[record.source.resourceID]))
            }
            buckets[workspace, default: []].append(message)
        }
        var graphs: [String: Self] = [:]
        for workspace in Set(buckets.keys).union(available.keys) {
            let all = (buckets[workspace] ?? []).enumerated().sorted {
                $0.element.communication.createdAt == $1.element.communication.createdAt
                    ? $0.offset < $1.offset
                    : $0.element.communication.createdAt < $1.element.communication.createdAt
            }.map(\.element)
            // Keep active requests even when old, then fill the remaining recent window.
            let active = Array(all.filter(\.active).suffix(recentLimit)),
                activeIDs = Set(active.map(\.id))
            let recent = all.filter { !activeIDs.contains($0.id) }.suffix(
                max(0, recentLimit - active.count))
            let included = activeIDs.union(recent.map(\.id))
            let messages = all.filter { included.contains($0.id) }
            var stations = Dictionary(
                (available[workspace] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            for message in messages {
                if message.auxiliary { continue }
                for endpoint in [message.communication.source, message.communication.destination] {
                    var station = stations[endpoint.id] ?? TubeStation(endpoint: endpoint)
                    station.endpoint = endpoint
                    if let current = index.node(endpoint.resourceID), endpoint.kind == .agent {
                        station.endpoint = AgentEndpoint(
                            id: endpoint.id, resourceID: endpoint.resourceID, name: current.title,
                            kind: endpoint.kind, providerID: endpoint.providerID)
                    }
                    if station.status != .running || message.active {
                        station.status = message.status
                    }
                    station.waitingForApproval =
                        station.waitingForApproval || message.waitingForApproval
                    stations[endpoint.id] = station
                }
            }
            func rank(_ station: TubeStation) -> Int {
                if station.endpoint.kind == .person { return 0 }
                if let taskID,
                    let role = index.node(taskID)?.task?.agents[station.endpoint.resourceID]
                {
                    return (AgentTask.Role.allCases.firstIndex(of: role) ?? 0) + 1
                }
                return station.endpoint.kind == .agent ? 10 : 20
            }
            let ordered = stations.values.sorted {
                if rank($0) != rank($1) { return rank($0) < rank($1) }
                return $0.endpoint.name == $1.endpoint.name
                    ? $0.id < $1.id
                    : $0.endpoint.name.localizedStandardCompare($1.endpoint.name)
                        == .orderedAscending
            }
            var graph = Self(
                workspaceID: workspace, taskID: taskID, stations: ordered, messages: messages,
                totalCount: all.count)
            graph.trace = TaskTraceLayout.project(graph, index: index, now: Date())
            var replyForPrompt: [String: String] = [:], callForResource: [String: String] = [:]
            for message in messages {
                switch message.communication.kind {
                case .reply:
                    if let prompt = index.node(message.resourceID)?.parentID { replyForPrompt[prompt] = message.id }
                case .toolCall: callForResource[message.resourceID] = message.id
                default: break
                }
            }
            for message in messages {
                switch message.communication.kind {
                case .reply, .toolCall: graph.traceSpanIDs[message.id] = message.id
                case .handoff where message.communication.deliveryID != nil: graph.traceSpanIDs[message.id] = message.id
                case .prompt, .handoff: graph.traceSpanIDs[message.id] = replyForPrompt[message.resourceID]
                case .toolResult: graph.traceSpanIDs[message.id] = callForResource[message.resourceID]
                }
            }
            graphs[workspace] = graph
        }
        return graphs
    }
}
