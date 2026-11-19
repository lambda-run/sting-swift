import Testing
import StingProtocol
import StingRender

struct BuiltinWorkspaceViewTests {
    @Test(arguments: [nil, "removed"] as [String?])
    func browsingFromEmptyPaneOpensTreeInThatPane(resourceID: String?) throws {
        let empty = Pane(id: "empty", resourceID: resourceID)
        let browser = Pane(id: "browser", content: .tree)
        let initial = PaneTree.split(.horizontal, 0.5, .leaf(empty), .leaf(browser))
        let result = initial.ensuringView(.workspace, in: empty.id, reuseOtherPanes: false)
        #expect(result.target.paneID == empty.id)
        let activated = result.tree.updating(empty.id) { $0.activateTab(result.target.itemID) }
        let pane = try #require(activated.leaves.first { $0.id == empty.id })
        #expect(pane.content == .tree)
        #expect(empty.tabs.allSatisfy { pane.tabs.contains($0) })
        #expect(activated.leaves.first { $0.id == browser.id } == browser)
        let repeated = activated.ensuringView(.workspace, in: empty.id, reuseOtherPanes: false)
        #expect(repeated.tree == activated)
        #expect(repeated.target == result.target)
        var state = CanvasState()
        state.sidebar = false
        state.panes = activated
        let frame = WorkspaceLayout().draw(
            snapshot: .init(), state: state, width: 900, height: 600, frames: [:])
        #expect(!frame.hits.contains { $0.action == .browseResources && $0.value == empty.id })
    }
    @Test func everyBuiltinViewCanBeRecoveredFromAnEmptyWindow() {
        for view in BuiltinWorkspaceView.allCases {
            let reopened = PaneTree.empty.ensuringView(view)
            #expect(reopened.tree.leaves.count == 1)
            #expect(reopened.tree.leaves[0].tabs.count == 1)
            #expect(view.matches(reopened.tree.leaves[0].tabs[0]))
            let repeated = reopened.tree.ensuringView(view)
            #expect(repeated.tree == reopened.tree)
            #expect(repeated.target.itemID == reopened.target.itemID)
        }
    }
    @Test func reopeningWorkspacePreservesOtherTabsAndUsesExistingPane() throws {
        var pane = Pane(id: "mixed", resourceID: "file")
        let task = BuiltinWorkspaceView.tasks.makeTab()
        pane.tabs.append(task)
        let initial = PaneTree.leaf(pane)
        let recovered = initial.ensuringView(.workspace, in: "mixed")
        #expect(recovered.tree.leaves.count == 1)
        #expect(recovered.tree.leaves[0].tabs.count == 3)
        #expect(recovered.tree.leaves[0].tabs[0] == pane.tabs[0])
        #expect(recovered.tree.leaves[0].tabs[1] == task)
        let closed = recovered.tree.updating("mixed") { $0.closeTab(recovered.target.itemID) }
        let again = closed.ensuringView(.workspace, in: "mixed")
        #expect(again.tree.leaves[0].tabs.count == 3)
        #expect(again.target.itemID != recovered.target.itemID)
    }
    @Test func existingWorkspaceIsFoundInAnotherPaneWithoutDuplication() {
        var treePane = Pane(id: "tree", content: .tree)
        treePane.navigationMode = .tube
        let tabs = treePane.tabs
        let tree = PaneTree.split(
            .horizontal, 0.5, .leaf(Pane(id: "other", resourceID: "note")), .leaf(treePane))
        let existing = tree.ensuringView(.workspace, in: "other")
        #expect(existing.tree == tree)
        #expect(existing.target.paneID == "tree")
        #expect(tabs.contains { $0.id == existing.target.itemID && $0.navigationMode == .tree })
    }
    @Test func headerRemainsDraggableAndTreeShortcutAvailableWithoutAnyPanes() throws {
        var state = CanvasState()
        state.sidebar = false
        state.panes = .empty
        let list = WorkspaceLayout().draw(
            snapshot: .init(), state: state, width: 800, height: 600, frames: [:])
        #expect(list.hit(x: 250, y: 20)?.action == .windowDrag)
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        #expect(registry.binding(for: .navigationTree) == "cmd+shift+e")
    }
}
