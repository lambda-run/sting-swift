import StingProtocol

/// A folder tab is a scoped view of the workspace tree, with the same state and controls.
public enum ResourceTreeScope {
    public static func supports(_ node: ResourceNode) -> Bool {
        switch node.content {
        case .workspace, .folder, .directory, .project, .machine: true
        default: false
        }
    }
    public static func root(for pane: Pane, index: WorkspaceIndex) -> String? {
        guard pane.content == .resource, pane.view == .automatic,
            let node = index.node(pane.resourceID), supports(node)
        else { return nil }
        return node.id
    }
}

public enum PaneDeleteTarget: Equatable { case treeRows, documentLines }

public enum PaneUndoTarget: Equatable, Sendable {
    case workspace
    case resource(String)

    public var command: WorkspaceCommand {
        switch self {
        case .workspace: .undo
        case .resource(let id): .undoResource(id: id)
        }
    }
}

public extension CanvasState {
    /// Folder tabs own tree operations even though the tab stores a resource ID.
    /// The folder itself isn't the item that was moved, copied or removed.
    func undoTarget(in pane: Pane, index: WorkspaceIndex) -> PaneUndoTarget? {
        if pane.content == .tree || showsTree(in: pane, index: index) { return .workspace }
        guard pane.content == .resource, let id = pane.resourceID else { return nil }
        return .resource(id)
    }

    func deleteTarget(for command: CommandID, index: WorkspaceIndex) -> PaneDeleteTarget? {
        guard let pane = panes.leaves.first(where: { $0.id == activePane }) else { return nil }
        if showsTree(in: pane, index: index) {
            return command == .remove || command == .removeLine ? .treeRows : nil
        }
        guard command == .removeLine || command == .deleteTextLine,
            pane.content == .resource, tubeInspection?.paneID != pane.id,
            let id = pane.resourceID, let node = index.node(id) else { return nil }
        if editing[pane.id] == id { return .documentLines }
        guard node.remoteFileSource == nil, node.actionCall == nil, node.actionResult == nil,
            (pane.view == .automatic ? ResourceViewKind.preferred(for: node) : pane.view) == .text
        else { return nil }
        switch node.content {
        case .textFile, .artifact, .note: return .documentLines
        default: return nil
        }
    }

    func showsTree(in pane: Pane, index: WorkspaceIndex) -> Bool {
        (pane.content == .tree && navigationMode(for: pane) == .tree)
            || ResourceTreeScope.root(for: pane, index: index) != nil
    }
    func treeScroll(in pane: Pane) -> Double {
        pane.content == .resource ? (paneScroll[pane.id] ?? 0) : treeScroll
    }
    mutating func setTreeScroll(_ offset: Double, in pane: Pane) {
        if pane.content == .resource {
            paneScroll[pane.id] = offset
            panes = panes.updating(pane.id) { $0.saveScroll(offset) }
        } else {
            treeScroll = offset
        }
    }
}
