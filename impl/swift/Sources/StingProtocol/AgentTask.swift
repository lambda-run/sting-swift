import Foundation

/// A task owns its team and transcript; files and machines retain their existing ownership.
public struct AgentTask: Codable, Equatable, Sendable {
    public enum Role: String, Codable, CaseIterable, Sendable {
        case coordinator, builder, reviewer
        public var title: String { rawValue.capitalized }
        public var purpose: String {
            switch self {
            case .coordinator:
                "Break down the request, delegate concrete work, obtain a review, and report the actual outcome."
            case .builder:
                "Investigate and carry out the requested work using the task's resources and tools."
            case .reviewer:
                "Independently inspect the work and its evidence; report defects, risks, and verification."
            }
        }
    }
    public var isolation: TaskVMProvider?
    public var objective: String
    public var agents: [String: Role]
    public var activeOperationID: String?
    public var contextIDs: [String]
    public init(
        objective: String, agents: [String: Role], activeOperationID: String? = nil,
        contextIDs: [String] = [], isolation: TaskVMProvider? = nil
    ) {
        self.objective = objective
        self.agents = agents
        self.activeOperationID = activeOperationID
        self.contextIDs = contextIDs
        self.isolation = isolation
    }
    public var coordinatorID: String? { agents.first { $0.value == .coordinator }?.key }
    public static func owner(of id: String, index: WorkspaceIndex) -> ResourceNode? {
        (index.ancestors(of: id) + [index.node(id)].compactMap { $0 }).last { $0.task != nil }
    }
    public static func status(
        of node: ResourceNode, snapshot: WorkspaceSnapshot, index: WorkspaceIndex
    ) -> String {
        lazy var ids = index.subtree(of: node.id)
        if (snapshot.hostRequests ?? []).contains(where: { request in
            guard case .approval = request.kind else { return false }
            return ids.contains(request.operationID)
        }) {
            return "Waiting for approval"
        }
        if node.status == .complete,
            ids.contains(where: { index.node($0)?.status == .failed })
        {
            return "Completed · inspect failed actions"
        }
        return node.status == .idle ? "Ready" : node.status.rawValue.capitalized
    }
}
