import StingProtocol

/// Reparenting a workspace resource is distinct from moving a file on disk.
public enum ResourceDrop {
    public static func canOpen(_ ids: [String], in pane: Pane, index: WorkspaceIndex) -> Bool {
        pane.content == .resource && !ids.isEmpty && ids.allSatisfy { index.node($0) != nil }
    }

    public static func canLinkFolder(_ id: String, to workspaceID: String, in snapshot: WorkspaceSnapshot) -> Bool {
        (try? WorkspaceFolderReference(sourceID: id, workspaceID: workspaceID, snapshot: snapshot)) != nil
    }
    public static func fileDestination(row: ResourceNode?, scopedRoot: ResourceNode?) -> ResourceNode? {
        let target = row.flatMap { $0.content.filePath == nil ? $0 : nil } ?? scopedRoot
        return target.flatMap { WorkspaceFolderReference.path(of: $0) == nil ? nil : $0 }
    }

    public static func moveUp(_ node: ResourceNode, in index: WorkspaceIndex) -> LocalFileDrop? {
        guard WorkspaceFolderReference.path(of: node) != nil,
            let destination = index.node(node.parentID)?.parentID else { return nil }
        let drop = LocalFileDrop(source: .resources([node.id]), folderID: destination, copy: false)
        return (try? drop.entries(in: index)) == nil ? nil : drop
    }

    public static func canHoldFileLinks(_ target: ResourceNode, index: WorkspaceIndex) -> Bool {
        guard target.collection == nil, LocalFileDrop.isLocal(target, in: index) else { return false }
        switch target.content {
        case .workspace, .folder, .conversation, .agent, .message: return true
        default: return false
        }
    }

    public static func canLinkFiles(_ ids: [String], to target: ResourceNode, index: WorkspaceIndex) -> Bool {
        canHoldFileLinks(target, index: index)
            && (1...LocalFileDrop.maximumFiles).contains(ids.count)
            && ids.allSatisfy { id in
                guard let node = index.node(id), LocalFileDrop.isLocal(node, in: index),
                    let path = node.content.filePath
                else { return false }
                return path.hasPrefix("/")
            }
    }

    public static func canMove(_ id: String, under parentID: String, in snapshot: WorkspaceSnapshot)
        -> Bool
    {
        guard id != parentID, let source = snapshot.node(id), snapshot.node(parentID) != nil,
            source.parentID != parentID, source.content.diskPath == nil, source.collection == nil,
            source.content != .workspace, !source.content.isLocalMachine
        else { return false }
        return !snapshot.ancestors(of: parentID).contains(where: { $0.id == id })
    }
}
