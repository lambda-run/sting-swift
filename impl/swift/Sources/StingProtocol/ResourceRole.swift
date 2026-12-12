import Foundation

/// Persisted identity for managed resources. Titles remain user-editable labels.
public enum ResourceRole: String, Codable, Sendable {
    case workspaceAssistant
    case chatMedia

    public var initialTitle: String {
        switch self {
        case .workspaceAssistant: "Workspace orchestrator"
        case .chatMedia: "img"
        }
    }
    public var content: NodeContent {
        switch self {
        case .workspaceAssistant: .conversation
        case .chatMedia: .folder
        }
    }
    public func resource(in snapshot: WorkspaceSnapshot, parentID: String) -> ResourceNode? {
        snapshot.nodes.first { $0.parentID == parentID && $0.role == self && $0.content == content }
    }
}
