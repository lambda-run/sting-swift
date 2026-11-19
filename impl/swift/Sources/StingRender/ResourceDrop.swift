import StingProtocol

/// Reparenting a workspace resource is distinct from moving a file on disk.
public enum ResourceDrop {
    public static func canLinkFolder(_ id: String, to workspaceID: String, in snapshot: WorkspaceSnapshot) -> Bool {
        (try? WorkspaceFolderReference(sourceID: id, workspaceID: workspaceID, snapshot: snapshot)) != nil
    }
    public static func canMove(_ id: String, under parentID: String, in snapshot: WorkspaceSnapshot)
        -> Bool
    {
        guard id != parentID, let source = snapshot.node(id), snapshot.node(parentID) != nil,
            source.parentID != parentID, source.filePath == nil,
            WorkspaceFolderReference.path(of: source) == nil, source.collection == nil,
            source.content != .workspace, !source.content.isLocalMachine
        else { return false }
        return !snapshot.ancestors(of: parentID).contains(where: { $0.id == id })
    }
}
