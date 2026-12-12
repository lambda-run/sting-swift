import StingProtocol

/// Navigation resolves against displayed rows, so hidden siblings are never selected.
public enum TreeNavigation {
    public enum Click: Equatable, Sendable { case select, toggle, open }
    public static func click(node: ResourceNode, count: Int, modified: Bool = false) -> Click {
        guard ResourceTreeScope.supports(node), !modified else { return count > 1 ? .open : .select }
        return count > 1 ? .open : .toggle
    }
    public enum Action: Equatable, Sendable { case expand, collapse, select(String), none }
    public static func action(
        forward: Bool, node: ResourceNode, expanded: Bool, rows: [(ResourceNode, Int)]
    ) -> Action {
        action(forward: forward, node: node, expanded: expanded, projection: TreeProjection(rows: rows))
    }
    public static func action(
        forward: Bool, node: ResourceNode, expanded: Bool, projection: TreeProjection
    ) -> Action {
        let rows = projection.rows
        guard let row = projection.rowIndices[node.id] else { return .none }
        let child = row + 1 < rows.count && rows[row + 1].depth > rows[row].depth ? rows[row + 1].id : nil
        if forward {
            if !expanded { return .expand }
            return child.map(Action.select) ?? .none
        }
        if expanded, child != nil || node.content.kind == .folder || node.content.kind == .project {
            return .collapse
        }
        guard let parent = node.parentID, projection.rowIndices[parent] != nil else {
            return .none
        }
        return .select(parent)
    }
}
