import Testing
import StingProtocol
import StingRender

struct PaneJunctionMarkerTests {
    @Test func releasedDragResolvesHandleAtNewIntersection() throws {
        let workspace = Rect(200, 40, 1000, 600)
        let tree = PaneTree.split(
            .horizontal, 0.5,
            .split(.vertical, 0.5, .leaf(Pane(id: "a")), .leaf(Pane(id: "b"))),
            .leaf(Pane(id: "c")))

        for sidebar in [false, true] {
            let original = try #require(
                PaneJunction.all(
                    in: workspace, sidebar: sidebar, dividers: tree.dividers(in: workspace)
                ).first { $0.sidebar == sidebar })
            let startX = original.centerX(paneGap: 8) + 3
            let startY = original.y - 2
            let offsetX = sidebar ? 0.0 : 80.0
            let offsetY = 60.0
            let drag = PaneJunctionDrag(tree: tree, junction: original, x: startX, y: startY)
            let moved = drag.tree(atX: startX + offsetX, y: startY + offsetY, in: workspace)
            let dividers = moved.dividers(in: workspace)
            let target = PaneHandles.target(
                x: startX + offsetX, y: startY + offsetY, workspace: workspace,
                sidebar: sidebar, dividers: dividers, headers: [], paneGap: 8)

            guard case .junction(let released) = target else {
                Issue.record("The released pointer must still target the moved junction")
                continue
            }
            #expect(released != original)
            #expect(released.paths == original.paths)
            #expect(abs(released.x - original.x - offsetX) < 0.001)
            #expect(abs(released.y - original.y - offsetY) < 0.001)
            #expect(
                PaneHandles.target(
                    x: startX, y: startY, workspace: workspace,
                    sidebar: sidebar, dividers: dividers, headers: [], paneGap: 8)
                    != .junction(original))
        }
    }

    @Test func sidebarMarkerHasEqualClearanceFromActualPaneSurfaces() throws {
        let layout = WorkspaceLayout()
        let tree = PaneTree.split(
            .vertical, 0.5, .leaf(Pane(id: "upper")), .leaf(Pane(id: "lower")))
        for placement in [SidebarPlacement.left, .right] {
            for gap in [4.0, 8, 16, 32] {
                let workspace = layout.workspaceRect(
                    width: 1000, height: 600, sidebarWidth: 220, paneGap: gap,
                    sidebarPlacement: placement)
                let sidebar = layout.sidebarRect(
                    width: 1000, height: 600, sidebarWidth: 220, paneGap: gap, placement: placement)
                let frames = tree.frames(in: workspace)
                let upper = WorkspaceStyle.surface(
                    try #require(frames["upper"]), gap: gap, workspace: workspace)
                let lower = WorkspaceStyle.surface(
                    try #require(frames["lower"]), gap: gap, workspace: workspace)
                let junction = try #require(
                    PaneJunction.all(
                        in: workspace, sidebar: true, dividers: tree.dividers(in: workspace),
                        sidebarPlacement: placement
                    ).first)
                let marker = junction.markerRect(paneGap: gap, sidebarPlacement: placement)
                let left = placement == .left ? sidebar.x + sidebar.width : upper.x + upper.width
                let right = placement == .left ? upper.x : sidebar.x
                #expect(abs((marker.x - left) - (right - marker.x - marker.width)) < 0.001)
                #expect(marker.x > left && marker.x + marker.width < right)
                #expect(
                    abs(marker.y + marker.height / 2 - (upper.y + upper.height + lower.y) / 2)
                        < 0.001)
                #expect(junction.hitRect(paneGap: gap, sidebarPlacement: placement).width == 28)
                var list = DisplayList(width: 1000, height: 600)
                PaneHandles.draw(
                    .junction(junction), x: left, y: junction.y, workspace: workspace,
                    dividers: tree.dividers(in: workspace), headers: [], into: &list, paneGap: gap,
                    sidebarPlacement: placement)
                #expect(list.commands.count == 2)
                if case .line(let x, let top, let endX, let bottom, _, _) = list.commands[0] {
                    #expect(x == endX)
                    #expect(top == marker.y && bottom == marker.y + marker.height)
                    #expect(x == (placement == .left ? marker.x : marker.x + marker.width))
                } else {
                    Issue.record("Junction should draw a bracket stem")
                }
                if case .line(_, let y, _, let endY, _, _) = list.commands[1] {
                    #expect(y == junction.y && endY == junction.y)
                } else {
                    Issue.record("Junction should draw a bracket arm")
                }
            }
        }
    }

    @Test func internalMarkerStaysAtTheIntersectionWithRoomAroundIt() throws {
        let workspace = Rect(0, 40, 1000, 600)
        let tree = PaneTree.split(
            .horizontal, 0.5,
            .split(.vertical, 0.5, .leaf(Pane(id: "a")), .leaf(Pane(id: "b"))),
            .leaf(Pane(id: "c")))
        let junction = try #require(
            PaneJunction.all(in: workspace, sidebar: false, dividers: tree.dividers(in: workspace))
                .first)
        let marker = junction.markerRect(paneGap: 8)
        #expect(marker.x + marker.width / 2 == junction.x)
        #expect(marker.y + marker.height / 2 == junction.y)
        #expect(marker.width == 4 && marker.height == 28)
    }
}
