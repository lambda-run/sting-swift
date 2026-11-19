import StingProtocol

public extension CanvasState {
    /// Apply the whole request on a copy so a missing target cannot leave half a layout.
    mutating func arrange(_ arrangement: PaneArrangement, chatPaneID: String? = nil) throws {
        try arrangement.validate()
        var next = self
        for change in arrangement.changes {
            switch change.operation {
            case .show, .hide:
                let visible = change.operation == .show
                if change.pane == "inspector" {
                    next.setInspectorVisible(visible)
                } else {
                    next.setNavigationVisible(visible)
                }
            case .move:
                let id = try next.arrangementPane(change.pane, chatPaneID: chatPaneID)
                let position = PaneDropPosition(rawValue: change.position!.rawValue)!
                let share = change.ratio ?? 0.5
                if change.target == nil || change.target == "workspace" {
                    guard let pane = next.panes.leaves.first(where: { $0.id == id }) else {
                        throw WorkspaceError.invalid("Pane is unavailable: \(id)")
                    }
                    if let remaining = next.panes.removing(id) {
                        let axis: Axis =
                            position == .left || position == .right ? .horizontal : .vertical
                        let before = position == .left || position == .top
                        next.panes =
                            before
                            ? .split(axis, share, .leaf(pane), remaining)
                            : .split(axis, 1 - share, remaining, .leaf(pane))
                    }
                } else {
                    let target = try next.arrangementPane(change.target!, chatPaneID: chatPaneID)
                    guard id != target else {
                        throw WorkspaceError.invalid("A pane cannot be moved beside itself")
                    }
                    next.panes = next.panes.docking(id, beside: target, at: position, share: share)
                }
            case .resize:
                let id = try next.arrangementPane(change.pane, chatPaneID: chatPaneID)
                let axis: Axis = change.axis == .horizontal ? .horizontal : .vertical
                next.panes = try next.panes.settingShare(change.ratio!, of: id, axis: axis)
            }
        }
        if !next.panes.leaves.contains(where: { $0.id == next.activePane }) {
            next.activePane = next.panes.leaves.first?.id ?? ""
        }
        try PaneLayoutMemory(state: next).validate()
        self = next
    }

    private mutating func arrangementPane(_ selector: String, chatPaneID: String?) throws -> String
    {
        let content: PaneContent?
        switch selector {
        case "navigation", "sidebar":
            setNavigationVisible(true)
            content = .navigation
        case "inspector":
            setInspectorVisible(true)
            content = .inspector
        case "tree": content = .tree
        case "resource": content = .resource
        case "chat":
            guard let chatPaneID, panes.leaves.contains(where: { $0.id == chatPaneID }) else {
                throw WorkspaceError.invalid("No chat pane is open")
            }
            return chatPaneID
        case "active":
            guard panes.leaves.contains(where: { $0.id == activePane }) else {
                throw WorkspaceError.invalid("No pane is active")
            }
            return activePane
        default: content = nil
        }
        if let content {
            let candidates = panes.leaves.filter { $0.tabs.contains { $0.content == content } }
            if let active = candidates.first(where: { $0.id == activePane }) { return active.id }
            if let first = candidates.first { return first.id }
        } else if panes.leaves.contains(where: { $0.id == selector }) {
            return selector
        }
        throw WorkspaceError.invalid("Pane is unavailable: \(selector)")
    }
}

private extension PaneTree {
    func settingShare(_ share: Double, of id: String, axis requested: Axis) throws -> PaneTree {
        func locate(_ tree: PaneTree, path: [Bool]) -> (path: [Bool], first: Bool)? {
            guard case .split(let axis, _, let a, let b) = tree else { return nil }
            let first = a.leaves.contains { $0.id == id }
            let second = b.leaves.contains { $0.id == id }
            guard first || second else { return nil }
            if let deeper = locate(first ? a : b, path: path + [!first]) { return deeper }
            return axis == requested ? (path, first) : nil
        }
        guard let split = locate(self, path: []) else {
            throw WorkspaceError.invalid("Pane has no split on that axis")
        }
        return resizing(path: split.path, fraction: split.first ? share : 1 - share)
    }
}
