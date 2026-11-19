import Testing
import StingRender

struct ResponsivePaneTests {
    @Test func defaultNarrowWorkspaceSharesSpaceWithTheInspector() throws {
        let state = CanvasState(), rect = WorkspaceLayout().workspaceRect(width: 600, height: 420)
        let frames = state.panes.frames(in: rect)
        let inspector = try #require(frames["inspector"]), main = try #require(frames["main"])
        #expect(inspector.width >= 180 && main.width >= 195)
        #expect(frames.values.allSatisfy { rect.contains($0) })
    }
    @Test func wideningRestoresTheSavedRatioWithoutMutatingTheLayout() throws {
        let tree = PaneTree.split(
            .horizontal, 0.8, .leaf(Pane(id: "main")),
            .leaf(Pane(id: "inspector", content: .inspector)))
        let wide = Rect(0, 0, 1600, 700), before = tree.frames(in: wide)
        let narrow = tree.frames(in: Rect(0, 0, 500, 700))
        #expect(abs((try #require(narrow["inspector"])).width - 220) < 0.001)
        #expect(tree.frames(in: wide) == before)
        if case .split(_, let ratio, _, _) = tree {
            #expect(ratio == 0.8)
        } else {
            Issue.record("Lost the saved split")
        }
    }
    @Test(arguments: [240.0, 392, 600, 1200])
    func visibleDividerAndPaneEdgesAlwaysAgree(width: Double) throws {
        let tree = CanvasState().panes, rect = Rect(10, 40, width, 360),
            frames = tree.frames(in: rect)
        let root = try #require(tree.dividers(in: rect).first)
        let main = try #require(frames["main"]), inspector = try #require(frames["inspector"])
        #expect(abs(root.hitRect.x - (main.x + main.width - 4)) < 0.001)
        #expect(abs(inspector.x - main.x - main.width - WorkspaceStyle.dividerWidth) < 0.001)
        #expect(
            abs(root.fraction * (rect.width - WorkspaceStyle.dividerWidth) - main.width) < 0.001)
        #expect(frames.values.allSatisfy { $0.width > 0 && rect.contains($0) })
    }
    @Test func draggingCannotCrushEitherSideWhenTheirMinimaFit() throws {
        let tree = PaneTree.split(
            .horizontal, 0.5, .leaf(Pane(id: "a")), .leaf(Pane(id: "b", content: .inspector)))
        for fraction in [0.2, 0.8] {
            let moved = tree.resizing(path: [], fraction: fraction),
                frames = moved.frames(in: Rect(0, 0, 600, 400))
            #expect((try #require(frames["a"])).width >= 240)
            #expect((try #require(frames["b"])).width >= 220)
        }
    }
}
