import Foundation

/// A saved agent with an optional first request. The same ID can be retried.
public struct AgentSpawn: Codable, Equatable, Sendable {
    public let id: UUID
    public let parentID: String
    public let name: String
    public let providerID: String
    public let objective: String?
    public let approvalMode: ApprovalMode
    public let options: InferenceOptions?

    public static let nameLimit = 120
    public static let objectiveByteLimit = 32_768

    public init(
        id: UUID = UUID(), parentID: String, name: String, providerID: String, objective: String?,
        approvalMode: ApprovalMode = .ask, options: InferenceOptions? = nil
    ) {
        self.id = id
        self.parentID = parentID
        self.name = name
        self.providerID = providerID
        self.objective = objective
        self.approvalMode = approvalMode
        self.options = options
    }

    public static func acceptsParent(_ node: ResourceNode) -> Bool {
        switch node.content {
        case .workspace, .project, .directory, .folder: true
        default: false
        }
    }

    public static func destination(
        for selection: String?, snapshot: WorkspaceSnapshot, index: WorkspaceIndex
    ) -> ResourceNode? {
        guard let selected = index.node(selection) else { return snapshot.primaryWorkspace }
        let chain = (index.ancestors(of: selected.id) + [selected])
            .prefix(while: { $0.task == nil }).reversed()
        return chain.first(where: { $0.content.kind == .project })
            ?? chain.first(where: acceptsParent) ?? snapshot.primaryWorkspace
    }
}
