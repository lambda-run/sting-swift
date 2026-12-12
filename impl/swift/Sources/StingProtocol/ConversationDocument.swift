import Foundation

/// Provider-neutral interchange. This document contains no credentials or API request settings.
public struct ConversationDocument: Codable, Sendable, Equatable {
    public var schema = "sting.conversation"
    public var version = 1
    public var id: String
    public var title: String
    public var parentConversationID: String?
    public var messages: [Message]
    public var childConversationIDs: [String]
    public var meta: Metadata?
    public struct Metadata: Codable, Equatable, Sendable {
        public var runs: [String: Run]
        public var messageQueue: [QueuedMessage]
    }
    public struct ToolExecution: Codable, Equatable, Sendable {
        public let call: ActionCall
        public let result: ActionResult?
        public let status: NodeStatus
        public let risk: ActionRiskDecision?
        public let startedAt: Date
        public let updatedAt: Date
    }
    public struct Run: Codable, Equatable, Sendable {
        public let toolExecutions: [ToolExecution]?
        public let status: NodeStatus
        public let connection: String?
        public let requests: [ConnectionUsage]?
        public let agentRounds: [AgentRoundPrompt]?
        public let localModelRequests: [LocalModelPrompt]?
        public let failure: ModelRequestFailure?
        public let errorOutput: String?
    }
    public func jsonData() throws -> Data {
        let encoder = WireCodec.encoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
    public struct Message: Codable, Sendable, Equatable {
        public var id: String
        public var parentID: String?
        public var role: MessageRole
        public var content: [Block]
        public var contextIDs: [String]
        public var providerFormat: ProviderFormat?
        public var providerItems: [ActionValue]?
        public var createdAt: Date
        public var text: String { content.compactMap(\.text).joined(separator: "\n") }
    }
    public struct Block: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable { case text, toolCall, toolResult }
        public var type: Kind = .text
        public var text: String?
        public var call: ActionCall?
        public var result: ActionResult?
        public init(text: String) { self.text = text }
        public init(call: ActionCall) {
            self.type = .toolCall
            self.call = call
        }
        public init(result: ActionResult) {
            self.type = .toolResult
            self.result = result
        }
    }
    public static func roots(
        in snapshot: WorkspaceSnapshot, index suppliedIndex: WorkspaceIndex? = nil
    ) -> [ResourceNode] {
        let index = suppliedIndex ?? WorkspaceIndex(snapshot)
        return snapshot.nodes.filter { node in
            [.conversation, .agent].contains(node.content.kind)
                || (node.content.kind == .message
                    && !index.ancestors(of: node.id).contains {
                        [.message, .conversation, .agent].contains($0.content.kind)
                    })
        }
    }
    public static func make(
        root: ResourceNode, snapshot: WorkspaceSnapshot, index suppliedIndex: WorkspaceIndex? = nil,
        roots suppliedRoots: [ResourceNode]? = nil
    ) -> Self {
        let index = suppliedIndex ?? WorkspaceIndex(snapshot)
        let conversationRoots = suppliedRoots ?? Self.roots(in: snapshot, index: index)
        let roots = Set(conversationRoots.map(\.id))
        func owner(_ node: ResourceNode) -> String? {
            index.ancestors(of: node.id).last(where: { roots.contains($0.id) })?.id
        }
        let turns = snapshot.nodes.filter {
            $0.actionCall == nil && $0.content.kind == .message
                && ($0.id == root.id || owner($0) == root.id)
        }
        let queue = (snapshot.messageQueue ?? []).filter {
            ConversationDestination.queueRoot(for: $0, snapshot: snapshot, index: index) == root.id
        }
        return make(root: root, index: index, turns: turns, queue: queue, parentID: owner(root),
            children: conversationRoots.filter { owner($0) == root.id }.map(\.id))
    }

    /// Assign each message once when exporting the whole workspace.
    public static func makeAll(in snapshot: WorkspaceSnapshot, index: WorkspaceIndex,
        roots: [ResourceNode]) -> [String: Self] {
        let ids = Set(roots.map(\.id))
        var parents: [String: String] = [:], children: [String: [String]] = [:]
        var turns: [String: [ResourceNode]] = [:]
        for node in snapshot.nodes {
            let isRoot = ids.contains(node.id)
            let isTurn = node.content.kind == .message && node.actionCall == nil
            guard isRoot || isTurn else { continue }
            let parent = index.ancestors(of: node.id).last { ids.contains($0.id) }?.id
            if isRoot, let parent {
                parents[node.id] = parent
                children[parent, default: []].append(node.id)
            }
            if isTurn, let owner = isRoot ? node.id : parent {
                turns[owner, default: []].append(node)
            }
        }
        let queues = Dictionary(grouping: snapshot.messageQueue ?? []) {
            ConversationDestination.queueRoot(for: $0, snapshot: snapshot, index: index)
        }
        return Dictionary(uniqueKeysWithValues: roots.map { root in
            (root.id, make(root: root, index: index, turns: turns[root.id] ?? [],
                queue: queues[root.id] ?? [], parentID: parents[root.id], children: children[root.id] ?? []))
        })
    }

    private static func make(root: ResourceNode, index: WorkspaceIndex, turns: [ResourceNode],
        queue: [QueuedMessage], parentID: String?, children: [String]) -> Self {
        var runs: [String: Run] = [:]
        var messages: [Message] = []
        for node in turns {
            guard case .message(let role, let body) = node.content else { continue }
            let parent = index.node(node.parentID)?.content.kind == .message ? node.parentID : nil
            if role == .assistant {
                let actions = index.children(of: node.id).compactMap { child -> ToolExecution? in
                    guard let call = child.actionCall else { return nil }
                    return ToolExecution(call: call, result: child.actionResult, status: child.status,
                        risk: child.actionRisk, startedAt: child.createdAt, updatedAt: child.updatedAt)
                }
                runs[node.id] = Run(toolExecutions: actions.isEmpty ? nil : actions, status: node.status, connection: node.modelProviderID,
                    requests: node.connectionUsage, agentRounds: node.agentRoundPrompts,
                    localModelRequests: node.localModelPrompts, failure: node.modelFailure,
                    errorOutput: node.status == .failed ? node.output : nil)
            }
            if let history = node.modelTurns, !history.isEmpty {
                var previous = parent
                for (index, turn) in history.enumerated() {
                    let id =
                        index == history.count - 1 ? node.id : node.id + ":turn:" + String(index)
                    var blocks: [Block] = turn.content.isEmpty ? [] : [Block(text: turn.content)]
                    blocks += turn.toolCalls.map(Block.init(call:))
                    blocks += turn.toolResults.map(Block.init(result:))
                    messages.append(
                        Message(
                            id: id, parentID: previous, role: turn.role, content: blocks,
                            contextIDs: node.contextIDs ?? [], providerFormat: turn.providerFormat,
                            providerItems: turn.providerItems, createdAt: node.createdAt))
                    previous = id
                }
            } else {
                messages.append(
                    Message(
                        id: node.id, parentID: parent, role: role, content: [Block(text: body)],
                        contextIDs: node.contextIDs ?? [], createdAt: node.createdAt))
            }
        }
        return Self(
            id: root.id, title: root.title, parentConversationID: parentID, messages: messages,
            childConversationIDs: children, meta: Metadata(runs: runs, messageQueue: queue))
    }
    /// Ancestor path only: siblings represent independent branches, not extra prompt history.
    public func branch(endingAt id: String) -> [Message] {
        let byID = Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) })
        var result: [Message] = [], next = byID[id], seen = Set<String>()
        while let message = next, seen.insert(message.id).inserted {
            result.insert(message, at: 0)
            next = message.parentID.flatMap { byID[$0] }
        }
        return result
    }
}
