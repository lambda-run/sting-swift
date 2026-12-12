import Foundation

/// A dismissal is saved too, so automatic pinning respects a user's choice.
public struct ChatPin: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable { case user, assistant, dismissed }
    public var source: Source
    public var date: Date
    public init(_ source: Source, date: Date = Date()) {
        self.source = source
        self.date = date
    }
    public var isPinned: Bool { source != .dismissed }
    public static func supports(_ node: ResourceNode) -> Bool {
        if node.actionCall != nil { return true }
        switch node.content {
        case .message, .note, .artifact: return true
        case .process: return node.execution?.isSession != true
        default: return false
        }
    }
    public static func conversation(for id: String, in snapshot: WorkspaceSnapshot) -> String? {
        guard let node = snapshot.node(id) else { return nil }
        let chain = snapshot.ancestors(of: id) + [node]
        return chain.last(where: { $0.content.kind == .conversation || $0.content.kind == .agent })?
            .id
            ?? chain.last(where: { $0.execution?.isSession == true })?.id
            ?? chain.first(where: { $0.content == .workspace })?.id
    }
    public static func outputResource(_ node: ResourceNode, in snapshot: WorkspaceSnapshot)
        -> ResourceNode
    {
        if case .object(let fields) = node.actionResult?.content,
            let id = fields[ActionField.operationID.rawValue]?.string,
            let output = snapshot.node(id), output.content.kind == .process
        {
            return output
        }
        return node
    }
}
