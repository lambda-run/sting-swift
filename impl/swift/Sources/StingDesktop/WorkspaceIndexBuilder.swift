import Foundation
import StingProtocol
import StingRender

/// Derived snapshot work stays off the main actor. Metrics do not invalidate row order.
actor WorkspaceIndexBuilder {
    private struct Shape: Equatable {
        let id: String
        let parent: String?
        let title: String
        let kind: NodeKind
        let hidden: Bool?
        let local: Bool
    }
    private var previous: [Shape] = []
    private var structureRevision = 0
    private struct TrafficShape: Equatable {
        let id: String
        let status: NodeStatus
        let finishedAt: Date?
        let tokens: Int?
        let records: [AgentCommunication]?
        let hasTranscript: Bool
        let hasResult: Bool
        let preview: String
        let task: AgentTask?
    }
    private var previousTraffic: [TrafficShape] = []
    private var previousApprovals: Set<String> = []
    private var graphs: [String: AgentTubeGraph] = [:]
    func prepare(_ snapshot: WorkspaceSnapshot) -> (
        index: WorkspaceIndex, structureRevision: Int, tubeGraphs: [String: AgentTubeGraph]
    ) {
        let shape = snapshot.nodes.map {
            Shape(
                id: $0.id, parent: $0.parentID, title: $0.displayTitle, kind: $0.content.kind,
                hidden: $0.isHidden, local: $0.content.isLocalMachine)
        }
        let structureChanged = shape != previous
        if structureChanged {
            structureRevision += 1
            previous = shape
        }
        let index = WorkspaceIndex(snapshot)
        let traffic = snapshot.nodes.compactMap { node -> TrafficShape? in
            guard
                node.task != nil || node.communications != nil || node.modelTurns?.isEmpty == false
                    || node.actionCall != nil || node.content.kind == .agent
            else { return nil }
            return TrafficShape(
                id: node.id, status: node.status,
                finishedAt: node.communications == nil || node.status == .running ? nil : node.updatedAt,
                tokens: node.metrics.tokens, records: node.communications,
                hasTranscript: node.modelTurns?.isEmpty == false,
                hasResult: node.actionResult != nil,
                preview: String(
                    (node.content.text.isEmpty ? node.output : node.content.text).prefix(140)),
                task: node.task)
        }
        let approvals = Set(
            (snapshot.hostRequests ?? []).compactMap { request -> String? in
                if case .approval = request.kind { return request.operationID }
                return nil
            })
        if structureChanged || traffic != previousTraffic || approvals != previousApprovals {
            graphs = AgentTubeGraph.projectTasks(snapshot, index: index, includeWorkspaceActivity: true)
            previousTraffic = traffic
            previousApprovals = approvals
        }
        return (index, structureRevision, graphs)
    }
}
