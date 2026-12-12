import Foundation
import Testing
import StingProtocol
import StingRender

struct WorkspaceResetTests {
    @Test(arguments: Array(1...9)) func missingNumberedPaneCreatesOnlyRequiredSlots(position: Int)
        throws
    {
        var state = CanvasState()
        state.panes = .empty
        let opened = state.focusPane(at: position)
        let pane = try #require(opened)
        #expect(state.panes.leaves.count == position)
        #expect(state.panes.leaves[position - 1].id == pane.id)
        #expect(state.activePane == pane.id)
        try PaneLayoutMemory(state: state).validate()
    }

    @Test func missingNumberedPaneRespectsHiddenPaneCapacity() throws {
        var state = CanvasState()
        state.panes = .leaf(Pane(id: "only"))
        state.activePane = "only"
        for index in 0..<(PaneLayoutMemory.maximumPanes - 2) {
            let pane = Pane(id: "hidden-\(index)", content: .navigation)
            let detached = try #require(PaneAttachment.detach(pane.id, from: .leaf(pane)))
            state.hiddenNavigation.append(detached.1)
        }
        try PaneLayoutMemory(state: state).validate()
        let original = state.panes
        #expect(state.focusPane(at: 3) == nil)
        #expect(state.panes == original && state.activePane == "only")
    }

    @Test func activeNumberedPaneCyclesItsTabsForEveryShortcut() throws {
        var state = CanvasState()
        state.panes = .empty
        for position in 1...9 {
            var pane = Pane(id: "pane-\(position)", resourceID: "first-\(position)")
            pane.open("second-\(position)")
            pane.open("third-\(position)")
            state.panes =
                position == 1
                ? .leaf(pane)
                : .split(.horizontal, 0.5, state.panes, .leaf(pane))
        }
        for position in 1...9 {
            state.activePane = "elsewhere"
            #expect(state.nextTabForFocusedPane(at: position) == nil)
            let focusedPane = state.focusPane(at: position)
            let pane = try #require(focusedPane)
            let originalTabs = pane.tabs
            for expected in [0, 1, 2, 0] {
                let target = try #require(state.nextTabForFocusedPane(at: position))
                #expect(target.paneID == pane.id)
                #expect(target.itemID == originalTabs[expected].id)
                state.panes = state.panes.updating(target.paneID) { $0.activateTab(target.itemID) }
                #expect(state.activePane == pane.id)
                #expect(state.panes.leaves.first { $0.id == pane.id }?.tabs == originalTabs)
            }
        }
    }

    @Test func numberedTabCyclingHandlesMissingEmptyAndSingleTabPanes() {
        var state = CanvasState()
        for pane in [Pane(id: "only"), Pane(id: "only", resourceID: "one")] {
            state.panes = .leaf(pane)
            state.activePane = pane.id
            for position in [0, 1, 2, 9] {
                #expect(state.nextTabForFocusedPane(at: position) == nil)
            }
        }
        state.panes = .empty
        #expect(state.nextTabForFocusedPane(at: 1) == nil)
    }

    @Test func numberedFocusUsesPaneOrderWithoutChangingTabs() throws {
        var state = CanvasState()
        let first = Pane(id: "first", resourceID: "one")
        let second = Pane(id: "second", resourceID: "two")
        let third = Pane(id: "third", resourceID: "three")
        state.panes = .split(
            .horizontal, 0.25, .leaf(first), .split(.vertical, 0.5, .leaf(second), .leaf(third)))
        let original = state.panes
        let selected = state.focusPane(at: 3)
        #expect(selected?.id == "third" && state.activePane == "third")
        #expect(state.panes == original)
        let frame = WorkspaceLayout().draw(
            snapshot: .init(), state: state, width: 1000, height: 700, frames: [:])
        #expect(
            frame.hits.contains {
                $0.action == .focusPane && $0.value == "third"
                    && $0.accessibility.label == "Focus pane 3, active"
            })
        let opened = state.focusPane(at: 9)
        let missing = try #require(opened)
        #expect(state.activePane == missing.id)
        #expect(state.panes.leaves.count == 9)
        #expect(Array(state.panes.leaves.prefix(3)) == [first, second, third])
        #expect(state.panes.leaves.dropFirst(3).allSatisfy { $0.tabs.isEmpty })
        let expanded = state.panes
        #expect(state.focusPane(at: 9)?.id == missing.id)
        #expect(state.panes == expanded)
        try PaneLayoutMemory(state: state).validate()
        state.panes = .empty
        let empty = state.focusPane(at: 1)
        #expect(empty != nil && state.panes.leaves.count == 1)
        #expect(state.activePane == empty?.id)
        let recovered = state.panes
        #expect(state.focusPane(at: 0) == nil)
        #expect(state.focusPane(at: 10) == nil)
        #expect(state.panes == recovered)
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        for command in PaneFocusCommand.allCases {
            let id = CommandID(rawValue: command.rawValue)
            #expect(registry.resolve("cmd+\(command.position)", scope: .global) == id)
            #expect(CommandFocusPolicy.allows(id, in: .textInput))
            #expect(!CommandFocusPolicy.allows(id, in: .dialog))
        }
        let remapped = try registry.applying(
            KeymapDocument(bindings: ["pane.focus.1": "cmd+alt+9"]))
        #expect(remapped.resolve("cmd+alt+9", scope: .global)?.rawValue == "pane.focus.1")
        #expect(CommandFocusPolicy.allows(.resetLayout, in: .document))
        #expect(!CommandFocusPolicy.allows(.resetLayout, in: .dialog))
    }

    @Test func emptyLayoutRecoversAndCanBeSaved() throws {
        var state = CanvasState()
        state.panes = .empty
        state.resetPaneLayout()
        for view in [BuiltinWorkspaceView.workspace, .navigation, .inspector] {
            #expect(state.panes.leaves.contains { $0.tabs.contains(where: view.matches) })
        }
        let memory = PaneLayoutMemory(state: state)
        try memory.validate()
        let restored = try JSONDecoder().decode(
            PaneLayoutMemory.self, from: JSONEncoder().encode(memory))
        #expect(restored.panes == state.panes)
        state.resetPaneLayout()
        #expect(state.panes == restored.panes)
    }

    @Test func resetPreservesTabsSelectionAndDraftBindings() throws {
        var state = CanvasState()
        var document = Pane(id: "document", resourceID: "file")
        document.open("chat")
        let tree = Pane(id: "tree", tab: BuiltinWorkspaceView.workspace.makeTab())
        state.panes = .split(.vertical, 0.22, .leaf(document), .leaf(tree))
        state.activePane = document.id
        state.selectedID = "file"
        state.editing[document.id] = "file"
        state.paneScroll[document.id] = 80
        state.resetPaneLayout()
        #expect(state.panes.leaves.first { $0.id == document.id } == document)
        #expect(state.panes.leaves.first { $0.id == tree.id } == tree)
        #expect(state.activePane == document.id)
        #expect(state.selectedID == "file")
        #expect(state.editing[document.id] == "file")
        #expect(state.paneScroll[document.id] == 80)
        try PaneLayoutMemory(state: state).validate()
    }

    @Test func hiddenViewsReturnWithoutLosingTheirTabs() throws {
        var state = CanvasState()
        state.setNavigationVisible(true)
        let before = Set(state.panes.leaves.flatMap(\.tabs).map(\.id))
        state.setNavigationVisible(false)
        state.setInspectorVisible(false)
        state.resetPaneLayout()
        #expect(state.hiddenNavigation.isEmpty && state.hiddenInspectors.isEmpty)
        #expect(before.isSubset(of: Set(state.panes.leaves.flatMap(\.tabs).map(\.id))))
        try PaneLayoutMemory(state: state).validate()
    }

    @Test func resetDoesNotExceedSavedLayoutCapacity() throws {
        var state = CanvasState()
        state.panes = .empty
        for index in 0..<PaneLayoutMemory.maximumPanes {
            let pane = Pane(id: "pane-\(index)", resourceID: "resource-\(index)")
            state.panes =
                state.panes.leaves.isEmpty
                ? .leaf(pane)
                : state.panes.splitting("pane-\(index-1)", axis: .horizontal, new: pane)
        }
        state.resetPaneLayout()
        #expect(state.panes.leaves.count == PaneLayoutMemory.maximumPanes)
        #expect(
            state.panes.leaves.flatMap(\.tabs).filter { $0.resourceID != nil }.count
                == PaneLayoutMemory.maximumPanes)
        try PaneLayoutMemory(state: state).validate()
    }
}
