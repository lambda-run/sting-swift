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

public extension CanvasState {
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
