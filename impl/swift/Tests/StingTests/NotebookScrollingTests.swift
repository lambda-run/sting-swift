import Testing
import StingProtocol
import StingRender

struct NotebookScrollingTests {
    @Test func cachedNotebookForAnotherResourceCannotRenderOrChangeScroll() async throws {
        let previous = ResourceNode(
            id: "previous", title: "Previous",
            content: .message(role: .user, body: "Content from the old resource"))
        let current = ResourceNode(
            id: "current", title: "Current",
            content: .message(role: .user, body: "Current resource"))
        let snapshot = WorkspaceSnapshot(nodes: [previous, current])
        var pane = Pane(id: "reader", resourceID: current.id)
        pane.saveScroll(73)
        var state = CanvasState()
        state.panes = .leaf(pane)
        state.paneScroll[pane.id] = 73
        state.notebooks[pane.id] = await NotebookPreparer().prepare(
            root: previous, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 700)

        #expect(state.notebook(for: pane) == nil)
        #expect(state.scrollNotebook(in: pane.id, viewport: Rect(0, 0, 700, 400)) == nil)
        #expect(state.paneScroll[pane.id] == 73)
        #expect(state.panes.leaves.first?.activeTab?.scroll == 73)

        state.notebooks[pane.id] = await NotebookPreparer().prepare(
            root: current, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 700)
        #expect(state.notebook(for: pane)?.rootID == current.id)
    }

    @Test func standaloneMessagePaneRecoversAnOverscrolledRestoredPosition() async throws {
        let root = ResourceNode(
            id: "message", title: "Message",
            content: .message(role: .user, body: "Explain the proof"))
        let reply = ResourceNode(
            id: "reply", parentID: root.id, title: "Reply",
            content: .message(
                role: .assistant, body: (1...80).map { "Proof step \($0)\n\n" }.joined()))
        let snapshot = WorkspaceSnapshot(nodes: [root, reply])
        var pane = Pane(id: "middle", resourceID: root.id)
        pane.saveScroll(30_000)
        var state = CanvasState()
        state.panes = .leaf(pane)
        let viewport = Rect(0, 0, 700, 700)
        state.notebooks[pane.id] = await NotebookPreparer().prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: viewport.width)
        let maximum = try #require(state.notebooks[pane.id]).scrollOffset(
            .greatestFiniteMagnitude, in: viewport)
        #expect(maximum > 0 && maximum < 30_000)
        // A restored pane starts with tab memory, before it has a live scroll entry.
        state.scrollNotebook(in: pane.id, viewport: viewport, by: -30)
        #expect(state.paneScroll[pane.id] == maximum - 30)
        #expect(state.panes.leaves.first?.activeTab?.scroll == maximum - 30)
    }

    private func fixture() async -> (CanvasState, WorkspaceSnapshot, [String: Rect]) {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let body = (1...100).map {
            "Paragraph \($0). A conversation long enough to scroll in either pane."
        }.joined(separator: "\n\n")
        let reply = ResourceNode(
            id: "reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: body))
        let snapshot = WorkspaceSnapshot(nodes: [root, reply])
        var state = CanvasState()
        state.sidebar = false
        state.panes = .split(
            .horizontal, 0.4, .leaf(Pane(id: "middle", resourceID: root.id)),
            .leaf(Pane(id: "right", resourceID: root.id)))
        state.activePane = "right"
        state.inputHeights["right"] = 112
        state.defersNotebookPreparation = true
        let workspace = WorkspaceLayout().workspaceRect(
            width: 1200, height: 800, sidebar: false, paneGap: state.paneGap,
            outerPadding: state.outerPadding)
        let frames = state.panes.frames(in: workspace)
        var viewports: [String: Rect] = [:]
        for pane in state.panes.leaves {
            let content = PaneTabsLayout(
                pane: pane,
                content: WorkspaceStyle.content(
                    frames[pane.id]!, gap: state.paneGap, workspace: workspace,
                    edgeInsets: state.surfaceInsets)
            ).content
            let viewport = SessionLayout(
                content: content, inputHeight: state.inputHeights[pane.id] ?? 0
            ).transcript
            viewports[pane.id] = viewport
            state.notebooks[pane.id] = await NotebookPreparer().prepare(
                root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot),
                width: viewport.width)
        }
        return (state, snapshot, viewports)
    }

    @Test func scrollingPastBottomThenUpMovesEveryPaneImmediately() async throws {
        var (state, snapshot, viewports) = await fixture()
        for id in ["middle", "right"] {
            let viewport = try #require(viewports[id])
            let pane = try #require(state.panes.leaves.first { $0.id == id })
            let notebook = try #require(state.notebook(for: pane))
            let bottom = notebook.scrollOffset(.greatestFiniteMagnitude, in: viewport)
            #expect(bottom > 1000)
            // Repeated wheel/momentum events at the bottom must not create hidden debt.
            for _ in 0..<100 { state.scrollNotebook(in: id, viewport: viewport, by: 500) }
            #expect(state.paneScroll[id] == bottom)
            let before = WorkspaceLayout().draw(
                snapshot: snapshot, state: state, width: 1200, height: 800, frames: [:])
            let otherID = id == "middle" ? "right" : "middle"
            let otherOffset = state.paneScroll[otherID]
            state.scrollNotebook(in: id, viewport: viewport, by: -40)
            #expect(state.paneScroll[id] == bottom - 40)
            #expect(state.panes.leaves.first { $0.id == id }?.activeTab?.scroll == bottom - 40)
            #expect(state.paneScroll[otherID] == otherOffset)
            #expect(state.activePane == "right")
            let after = WorkspaceLayout().draw(
                snapshot: snapshot, state: state, width: 1200, height: 800, frames: [:])
            let beforeLines = try #require(
                before.textDocuments.first { $0.id == id + ":transcript:chat" }
            ).lines
            let afterLines = try #require(
                after.textDocuments.first { $0.id == id + ":transcript:chat" }
            ).lines
            #expect(
                beforeLines.contains { old in
                    afterLines.contains {
                        $0.text == old.text && abs($0.rect.y - old.rect.y - 40) < 0.01
                    }
                })
        }
        try PaneLayoutMemory(state: state).validate()
    }

    @Test func staleOffsetsRecoverBeforeTheFirstWheelEventAndAfterResize() async throws {
        var (state, _, viewports) = await fixture()
        let viewport = try #require(viewports["middle"])
        let notebook = try #require(state.notebooks["middle"])
        let bottom = notebook.scrollOffset(.greatestFiniteMagnitude, in: viewport)
        state.paneScroll["middle"] = 1_000_000
        state.panes = state.panes.updating("middle") { $0.saveScroll(1_000_000) }
        state.scrollNotebook(in: "middle", viewport: viewport, by: -20)
        #expect(state.paneScroll["middle"] == bottom - 20)
        let tall = Rect(
            viewport.x, viewport.y, viewport.width, notebook.height(width: viewport.width) + 100)
        state.scrollNotebook(in: "middle", viewport: tall)
        #expect(state.paneScroll["middle"] == 0)
        #expect(state.panes.leaves.first { $0.id == "middle" }?.activeTab?.scroll == 0)
        let memory = PaneLayoutMemory(state: state)
        var restored = CanvasState()
        memory.restore(into: &restored)
        #expect(restored.panes.leaves.first { $0.id == "middle" }?.activeTab?.scroll == 0)
    }

    @Test func followingOutputOnlyAffectsItsOwnerAndShorterContentClampsBothPanes() async throws {
        var (state, _, viewports) = await fixture()
        let middle = try #require(viewports["middle"]), right = try #require(viewports["right"])
        state.scrollNotebook(in: "middle", viewport: middle, by: 120)
        state.scrollNotebook(in: "right", viewport: right, followOutput: true)
        #expect(state.paneScroll["middle"] == 120)
        let bottom = try #require(state.paneScroll["right"])
        #expect(bottom > 120)
        state.scrollNotebook(in: "middle", viewport: middle, by: -20)
        #expect(state.paneScroll["middle"] == 100 && state.paneScroll["right"] == bottom)
        state.scrollNotebook(in: "right", viewport: right, by: -20)
        state.scrollNotebook(in: "right", viewport: right)
        #expect(state.paneScroll["right"] == bottom - 20)
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let reply = ResourceNode(
            id: "reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: "Done"))
        let short = WorkspaceSnapshot(nodes: [root, reply])
        for (id, viewport) in viewports {
            state.notebooks[id] = await NotebookPreparer().prepare(
                root: root, snapshot: short, index: WorkspaceIndex(short), width: viewport.width)
            state.scrollNotebook(in: id, viewport: viewport)
            #expect(state.paneScroll[id] == 0)
            #expect(state.panes.leaves.first { $0.id == id }?.activeTab?.scroll == 0)
        }
    }
}
