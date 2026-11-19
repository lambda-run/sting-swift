import Testing
import StingProtocol
import StingRender

struct OuterPaddingTests {
    private let width = 1200.0, height = 800.0

    @Test func windowMarginAndPaneSpacingAreIndependent() throws {
        let layout = WorkspaceLayout()
        for placement in [SidebarPlacement.left, .right] {
            for outer in [0.0, 8, 24, 48] {
                for gap in [0.0, 1, 2, 4, 8, 16, 32] {
                    var state = CanvasState()
                    state.sidebarWidth = 220
                    state.sidebarPlacement = placement
                    state.outerPadding = outer
                    state.paneGap = gap
                    let workspace = layout.workspaceRect(
                        width: width, height: height, sidebarWidth: 220, paneGap: gap,
                        outerPadding: outer, sidebarPlacement: placement)
                    let sidebar = layout.sidebarRect(
                        width: width, height: height, sidebarWidth: 220, paneGap: gap,
                        outerPadding: outer, placement: placement)
                    let pane = WorkspaceStyle.surface(
                        workspace, gap: gap, workspace: workspace, edgeInsets: state.surfaceInsets)
                    #expect(pane.y == WorkspaceChrome.height + outer && sidebar.y == pane.y)
                    #expect(
                        pane.y + pane.height == height - WorkspaceStyle.footerHeight - outer - gap)
                    #expect(sidebar.y + sidebar.height == pane.y + pane.height)
                    if placement == .left {
                        #expect(sidebar.x == outer && pane.x + pane.width == width - outer)
                        #expect(pane.x - sidebar.x - sidebar.width == gap)
                    } else {
                        #expect(pane.x == outer && sidebar.x + sidebar.width == width - outer)
                        #expect(sidebar.x - pane.x - pane.width == gap)
                    }
                    let junctionTree = PaneTree.split(
                        .vertical, 0.5, .leaf(Pane(id: "a")), .leaf(Pane(id: "b")))
                    let junction = try #require(
                        PaneJunction.all(
                            in: workspace, sidebar: true,
                            dividers: junctionTree.dividers(in: workspace),
                            sidebarPlacement: placement
                        ).first)
                    let marker = junction.markerRect(paneGap: gap, sidebarPlacement: placement)
                    let gutterLeft =
                        placement == .left ? sidebar.x + sidebar.width : pane.x + pane.width
                    let gutterRight = placement == .left ? pane.x : sidebar.x
                    #expect(
                        abs(marker.x + marker.width / 2 - (gutterLeft + gutterRight) / 2) < 0.001)
                }
            }
        }
    }

    @Test func hiddenSidebarRetainsBothOuterMarginsAndInternalGaps() throws {
        var state = CanvasState()
        state.sidebar = false
        state.outerPadding = 24
        state.paneGap = 12
        let workspace = WorkspaceLayout().workspaceRect(
            width: width, height: height, sidebar: false, paneGap: state.paneGap,
            outerPadding: state.outerPadding)
        let tree = PaneTree.split(.horizontal, 0.5, .leaf(Pane(id: "a")), .leaf(Pane(id: "b")))
        let frames = tree.frames(in: workspace)
        let left = WorkspaceStyle.surface(
            try #require(frames["a"]), gap: state.paneGap, workspace: workspace,
            edgeInsets: state.surfaceInsets)
        let right = WorkspaceStyle.surface(
            try #require(frames["b"]), gap: state.paneGap, workspace: workspace,
            edgeInsets: state.surfaceInsets)
        #expect(left.x == 24 && right.x + right.width == width - 24)
        #expect(right.x - left.x - left.width == 12)
        #expect(left.y == right.y && left.height == right.height)
    }

    @Test func defaultPaddingPreservesPreviousGeometry() {
        let layout = WorkspaceLayout(), state = CanvasState()
        let previous = layout.workspaceRect(width: width, height: height, paneGap: 8)
        let current = layout.workspaceRect(
            width: width, height: height, paneGap: 8, outerPadding: state.outerPadding)
        #expect(current == previous)
        #expect(
            WorkspaceStyle.surface(
                current, gap: 8, workspace: current, edgeInsets: state.surfaceInsets)
                == WorkspaceStyle.surface(previous, gap: 8, workspace: previous))
    }

    @Test func renderedHeadersAndFooterUseTheSameInsetsAsEditorGeometry() throws {
        var state = CanvasState()
        state.outerPadding = 24
        state.paneGap = 12
        let layout = WorkspaceLayout()
        let workspace = layout.workspaceRect(
            width: width, height: height, sidebarWidth: state.sidebarWidth, paneGap: state.paneGap,
            outerPadding: state.outerPadding)
        let frames = state.panes.frames(in: workspace)
        let list = layout.draw(
            snapshot: WorkspaceSnapshot(nodes: []), state: state, width: width, height: height,
            frames: frames)
        for pane in state.panes.leaves {
            let frame = try #require(frames[pane.id])
            let surface = WorkspaceStyle.surface(
                frame, gap: state.paneGap, workspace: workspace, edgeInsets: state.surfaceInsets)
            let content = WorkspaceStyle.content(
                frame, gap: state.paneGap, workspace: workspace, edgeInsets: state.surfaceInsets)
            let close = try #require(
                list.hits.first { $0.action == .closePane && $0.value == pane.id })
            #expect(close.rect.x == surface.x + surface.width - 40)
            #expect(close.rect.y == surface.y + 2)
            #expect(close.rect.width == 32 && close.rect.height == 32)
            #expect(content.x == surface.x && content.width == surface.width)
            #expect(content.y == surface.y + WorkspaceStyle.paneHeaderHeight)
        }
        let footer = Rect(
            24, height - WorkspaceStyle.footerHeight - 24, width - 48, WorkspaceStyle.footerHeight)
        #expect(
            list.commands.contains { command in
                if case .rounded(let frame, _, let ink) = command {
                    return frame == footer && ink.role == .panel
                }
                return false
            })
    }
}
