import Foundation

public extension CanvasState {
    /// Focus in stable tree order, creating empty panes through a missing numbered slot.
    @discardableResult mutating func focusPane(at position: Int) -> Pane? {
        guard (1...9).contains(position) else { return nil }
        if position > panes.leaves.count {
            var next = self
            while next.panes.leaves.count < position {
                guard
                    next.panes.leaves.count + next.hiddenNavigation.count
                        + next.hiddenInspectors.count < PaneLayoutMemory.maximumPanes
                else { return nil }
                let pane = Pane()
                if let last = next.panes.leaves.last {
                    next.panes = next.panes.splitting(last.id, axis: .horizontal, new: pane)
                } else {
                    next.panes = .leaf(pane)
                }
            }
            guard (try? PaneLayoutMemory(state: next).validate()) != nil else { return nil }
            self = next
        }
        let pane = panes.leaves[position - 1]
        activePane = pane.id
        return pane
    }

    /// Repeating the active pane's numbered shortcut advances its tabs.
    func nextTabForFocusedPane(at position: Int) -> PaneControlTarget? {
        let groups = panes.leaves
        guard position > 0, position <= groups.count else { return nil }
        let pane = groups[position - 1]
        guard pane.id == activePane, pane.tabs.count > 1,
            let index = pane.tabs.firstIndex(where: { $0.id == pane.activeTabID })
        else { return nil }
        return PaneControlTarget(pane.id, pane.tabs[(index + 1) % pane.tabs.count].id)
    }

    /// Restore a useful arrangement without closing panes, tabs, or editor drafts.
    mutating func resetPaneLayout() {
        for attachment in hiddenNavigation.reversed() { panes = attachment.restore(in: panes) }
        for attachment in hiddenInspectors.reversed() { panes = attachment.restore(in: panes) }
        hiddenNavigation = []
        hiddenInspectors = []

        var groups = panes.leaves
        for view in [BuiltinWorkspaceView.workspace, .navigation, .inspector] {
            if !groups.contains(where: { $0.tabs.contains(where: view.matches) }) {
                if groups.count < PaneLayoutMemory.maximumPanes {
                    groups.append(Pane(tab: view.makeTab()))
                } else if let index = groups.firstIndex(where: { $0.tabs.count < 128 }) {
                    groups[index].tabs.append(view.makeTab())
                }
            }
        }
        // Keep identities and active tabs so native editors remain attached.
        let left = groups.filter { $0.content == .navigation }
        let right = groups.filter { $0.content == .inspector }
        let center = groups.filter { $0.content != .navigation && $0.content != .inspector }
        func stack(_ items: ArraySlice<Pane>) -> PaneTree {
            guard let first = items.first else { return .empty }
            guard items.count > 1 else { return .leaf(first) }
            let middle = items.index(items.startIndex, offsetBy: (items.count + 1) / 2)
            let head = items[..<middle], tail = items[middle...]
            return .split(
                .vertical, Double(head.count) / Double(items.count), stack(head), stack(tail))
        }
        var restored = stack(center[...])
        if !left.isEmpty {
            restored =
                center.isEmpty
                ? stack(left[...]) : .split(.horizontal, 0.18, stack(left[...]), restored)
        }
        if !right.isEmpty {
            restored =
                restored.leaves.isEmpty
                ? stack(right[...]) : .split(.horizontal, 0.8, restored, stack(right[...]))
        }
        panes = restored
        sidebar = false  // Navigation uses an ordinary pane.
        if !groups.contains(where: { $0.id == activePane }) {
            activePane = center.first?.id ?? groups[0].id
        }
    }
}
