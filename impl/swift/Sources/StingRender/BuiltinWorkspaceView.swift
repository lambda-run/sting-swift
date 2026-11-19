import Foundation

/// Built-in views remain available even after their last open tab is closed.
public enum BuiltinWorkspaceView: String, CaseIterable, Sendable {
    case workspace, openViews, tasks, navigation, inspector
    public var title: String {
        switch self {
        case .workspace: "Workspaces"
        case .openViews: "Open Views"
        case .tasks: "Tasks"
        case .navigation: "Navigation"
        case .inspector: "Inspector"
        }
    }
    public func matches(_ tab: PaneTab) -> Bool {
        switch self {
        case .workspace: tab.content == .tree && (tab.navigationMode ?? .tree) == .tree
        case .openViews: tab.content == .tree && tab.navigationMode == .openViews
        case .tasks: tab.content == .tree && tab.navigationMode == .tube
        case .navigation: tab.content == .navigation
        case .inspector: tab.content == .inspector
        }
    }
    public func makeTab() -> PaneTab {
        switch self {
        case .workspace: PaneTab(resourceID: nil, content: .tree, navigationMode: .tree)
        case .openViews: PaneTab(resourceID: nil, content: .tree, navigationMode: .openViews)
        case .tasks: PaneTab(resourceID: nil, content: .tree, navigationMode: .tube)
        case .navigation: PaneTab(resourceID: nil, content: .navigation)
        case .inspector: PaneTab(resourceID: nil, content: .inspector)
        }
    }
}

public extension PaneTree {
    func ensuringView(
        _ view: BuiltinWorkspaceView, in preferredPane: String? = nil, reuseOtherPanes: Bool = true
    ) -> (tree: PaneTree, target: PaneControlTarget) {
        for pane in leaves where reuseOtherPanes || pane.id == preferredPane {
            if let tab = pane.tabs.first(where: view.matches) {
                return (self, PaneControlTarget(pane.id, tab.id))
            }
        }
        let tab = view.makeTab()
        if let pane = leaves.first(where: { $0.id == preferredPane && $0.tabs.count < 128 })
            ?? leaves.first(where: { $0.tabs.count < 128 })
        {
            return (updating(pane.id) { $0.tabs.append(tab) }, PaneControlTarget(pane.id, tab.id))
        }
        let pane = Pane(tab: tab)
        let tree =
            leaves.isEmpty ? PaneTree.leaf(pane) : .split(.horizontal, 0.7, self, .leaf(pane))
        return (tree, PaneControlTarget(pane.id, tab.id))
    }
}
