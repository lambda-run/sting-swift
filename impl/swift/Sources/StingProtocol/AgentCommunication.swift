import Foundation

/// Communication is an overlay on ownership. These references never reparent resources.
public struct AgentEndpoint: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case person, agent, tool }
    public let id: String
    public let resourceID: String
    public let name: String
    public let kind: Kind
    public let providerID: String?
    public init(id: String, resourceID: String, name: String, kind: Kind, providerID: String? = nil)
    {
        self.id = id
        self.resourceID = resourceID
        self.name = name
        self.kind = kind
        self.providerID = providerID
    }
}

public struct AgentCommunication: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case prompt, reply, toolCall, toolResult, handoff
        public var title: String {
            switch self {
            case .prompt: "Prompt"
            case .reply: "Reply"
            case .toolCall: "Tool call"
            case .toolResult: "Tool result"
            case .handoff: "Agent handoff"
            }
        }
    }
    public let id: String
    public let source: AgentEndpoint
    public let destination: AgentEndpoint
    public let kind: Kind
    public let createdAt: Date
    /// The initiating model run bounds a delegation chain, including across ownership branches.
    public let rootOperationID: String
    public let originOperationID: String?
    /// Queue receipt and predecessor present on handoffs recorded by the mailbox.
    public var deliveryID: String?
    public var mailboxBlockerID: String?
    public init(
        id: String, source: AgentEndpoint, destination: AgentEndpoint, kind: Kind,
        createdAt: Date = Date(), rootOperationID: String, originOperationID: String? = nil
    ) {
        self.id = id
        self.source = source
        self.destination = destination
        self.kind = kind
        self.createdAt = createdAt
        self.rootOperationID = rootOperationID
        self.originOperationID = originOperationID
    }
}

public enum AgentTraffic {
    public static func workspace(for id: String, index: WorkspaceIndex) -> String {
        if index.node(id)?.content.kind == .workspace { return id }
        return index.ancestors(of: id).last(where: { $0.content.kind == .workspace })?.id ?? id
    }
    public static func agent(
        for id: String, providerID: String, snapshot: WorkspaceSnapshot, index: WorkspaceIndex
    ) -> AgentEndpoint {
        let chain = index.ancestors(of: id) + [index.node(id)].compactMap { $0 }
        let owner = chain.last(where: { $0.content.kind == .agent })
        let root =
            owner?.id ?? SessionIdentity.root(for: id, snapshot: snapshot, index: index) ?? id
        let title = owner?.title ?? index.node(root)?.title ?? providerID
        return AgentEndpoint(
            id: "agent:\(root):\(providerID)", resourceID: root, name: title, kind: .agent,
            providerID: providerID)
    }
    public static func person(workspaceID: String) -> AgentEndpoint {
        AgentEndpoint(
            id: "person:" + workspaceID, resourceID: workspaceID, name: "You", kind: .person)
    }
    public static func tool(_ node: ResourceNode, workspaceID: String) -> AgentEndpoint {
        let name = node.actionCall?.name ?? node.title
        return AgentEndpoint(
            id: "tool:\(workspaceID):\(name)", resourceID: node.id,
            name: BuiltinAction.resolve(name)?.title ?? name, kind: .tool)
    }
}

public struct AgentJoinInterval: Codable, Equatable, Sendable {
    public let deliveries: [String]
    public let openedAt: Date
    public var settledAt: Date?
    public init(deliveries: [String], openedAt: Date = Date()) {
        self.deliveries = deliveries
        self.openedAt = openedAt
    }
}
