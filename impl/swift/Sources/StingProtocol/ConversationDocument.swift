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
        var messages: [Message] = []
        for node in turns {
            guard case .message(let role, let body) = node.content else { continue }
            let parent = index.node(node.parentID)?.content.kind == .message ? node.parentID : nil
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
            id: root.id, title: root.title, parentConversationID: owner(root), messages: messages,
            childConversationIDs: conversationRoots.filter { owner($0) == root.id }.map(\.id))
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
