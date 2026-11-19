import StingProtocol

public enum QuickView: String, Sendable {
    case all, local, running, chats, files
    public func includes(_ node: ResourceNode, index: WorkspaceIndex) -> Bool {
        if self == .local { return index.localIDs.contains(node.id) }
        switch self {
        case .all: return true
        case .local: return false
        case .running: return node.status == .running
        case .chats: return [.conversation, .message].contains(node.content.kind)
        case .files:
            switch node.content {
            case .artifact, .textFile, .note, .directory, .project: return true
            default: return false
            }
        }
    }
    public func includes(_ node: ResourceNode, in snapshot: WorkspaceSnapshot) -> Bool {
        switch self {
        case .all: return true
        case .local:
            return node.content.isLocalMachine
                || snapshot.ancestors(of: node.id).contains { $0.content.isLocalMachine }
        case .running: return node.status == .running
        case .chats: return [.conversation, .message].contains(node.content.kind)
        case .files:
            switch node.content {
            case .artifact, .textFile, .note, .directory, .project: return true
            default: return false
            }
        }
    }
}
