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

    /// Legacy titles are used once to upgrade old snapshots, never for live lookup.
    public static func migrateLegacy(in snapshot: inout WorkspaceSnapshot) {
        if let workspace = snapshot.primaryWorkspace?.id,
            Self.workspaceAssistant.resource(in: snapshot, parentID: workspace) == nil,
            let index = snapshot.nodes.firstIndex(where: {
                $0.parentID == workspace && $0.role == nil
                    && $0.content == .conversation
                    && $0.title == Self.workspaceAssistant.initialTitle
            })
        {
            snapshot.nodes[index].role = .workspaceAssistant
        }
        let index = WorkspaceIndex(snapshot)
        for i in snapshot.nodes.indices {
            let node = snapshot.nodes[i]
            guard node.role == nil, node.content == .folder,
                node.title == Self.chatMedia.initialTitle,
                let parent = node.parentID,
                SessionIdentity.root(for: parent, snapshot: snapshot, index: index) == parent,
                Self.chatMedia.resource(in: snapshot, parentID: parent) == nil
            else { continue }
            snapshot.nodes[i].role = .chatMedia
        }
    }
}
