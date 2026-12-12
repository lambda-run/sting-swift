import OneShotUI
import StingProtocol

extension DisplayList {
    /// Secondary clicks and drops belong to the row, including its disclosure control.
    package func resourceRow(x: Double, y: Double) -> HitRegion? {
        guard let target = hit(x: x, y: y) else { return nil }
        switch target.action {
        case .select, .breadcrumb: return target
        case .expand:
            return hits.last {
                $0.action == .select && $0.value == target.value && $0.acceptsInput && $0.rect.contains(x, y)
            } ?? target
        default: return nil
        }
    }
}

package struct ResourceMenuTarget {
    package let resourceID: String
    package let paneID: String?
    package let location: WorktreeFileLocation?
    package let items: [UIMenuItem]

    package init(node: ResourceNode, tree: Pane?, index: WorkspaceIndex,
                 canAddResourcePane: Bool, conversationActions: [UIMenuItem]) {
        resourceID = node.id
        paneID = tree?.id
        let root = tree.flatMap { ResourceTreeScope.root(for: $0, index: index) }
        location = WorktreeFileLocation(node: node, treeRoot: root, index: index)
        var items: [UIMenuItem] = [.init("open", "Open")]
        if paneID != nil { items.append(.init("pane", "Open in New Pane", enabled: canAddResourcePane)) }
        items.append(.init("window", "Open in New Window"))
        if location?.finderURL != nil { items.append(.init("finder", "Show in Finder")) }
        items += conversationActions
        if location?.finderURL != nil, WorkspaceFolderReference.path(of: node) != nil {
            items.append(.init("workspace", "Add to Workspace…"))
        }
        if [.workspace, .conversation, .agent, .message].contains(node.content.kind) {
            items.append(.init("notifications", "Review in Notifications"))
        }
        items.append(.init("before-copy", "", kind: .separator))
        items.append(.init("copy", node.content.kind == .process ? "Copy Command" : "Copy Name"))
        if location != nil { items.append(.init("path", "Copy Path")) }
        if location?.relativePath != nil { items.append(.init("relativePath", "Copy Relative Path")) }
        items.append(.init("before-rename", "", kind: .separator))
        if ResourceDrop.moveUp(node, in: index) != nil {
            items.append(.init("moveUp", "Move Up One Level"))
        }
        items.append(.init("rename", "Rename…"))
        if node.status == .running { items.append(.init("stop", "Stop")) }
        items.append(.init("before-remove", "", kind: .separator))
        items.append(.init("remove", location?.finderURL == nil ? "Remove…" : "Move to Trash…",
            enabled: location == nil || location?.finderURL != nil, danger: true))
        self.items = items
    }
}
