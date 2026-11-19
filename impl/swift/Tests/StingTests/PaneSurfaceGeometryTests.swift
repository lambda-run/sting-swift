import Testing
import StingRender

struct PaneSurfaceGeometryTests {
    @Test func smallGapsRemainUniformAcrossNestedFractionalSplits() throws {
        let workspace = Rect(192.25, 40.5, 999.75, 700.25)
        let tree = PaneTree.split(
            .horizontal, 0.713,
            .split(.vertical, 0.397, .leaf(Pane(id: "upper")), .leaf(Pane(id: "lower"))),
            .leaf(Pane(id: "inspector")))
        let frames = tree.frames(in: workspace)
        let edges = WorkspaceStyle.EdgeInsets(left: 0, top: 0, right: 0, bottom: 0)
        for gap in [0.0, 1, 2, 8, 16] {
            func surface(_ id: String) throws -> Rect {
                WorkspaceStyle.surface(
                    try #require(frames[id]), gap: gap, workspace: workspace, edgeInsets: edges)
            }
            let upper = try surface("upper"), lower = try surface("lower"),
                inspector = try surface("inspector")
            #expect(abs(lower.y - upper.y - upper.height - gap) < 0.000001)
            #expect(abs(inspector.x - upper.x - upper.width - gap) < 0.000001)
            #expect(abs(inspector.x - lower.x - lower.width - gap) < 0.000001)
            #expect(upper.x == workspace.x && upper.y == workspace.y)
            #expect(abs(lower.y + lower.height - workspace.y - workspace.height) < 0.000001)
            #expect(abs(inspector.x + inspector.width - workspace.x - workspace.width) < 0.000001)
        }
    }

    @Test func panelFillAndBorderShareAnOuterBoundary() throws {
        var list = DisplayList(width: 300, height: 200)
        let bounds = Rect(0.25, 0.5, 100.75, 90.25)
        WorkspaceSurface.panel(bounds, rounded: true, glass: true, into: &list)
        guard case .rounded(let fill, let fillRadius, _) = list.commands[0],
            case .roundedStroke(let border, let borderRadius, _, _) = list.commands[1]
        else {
            Issue.record("Expected one panel fill and border")
            return
        }
        #expect(fill == bounds && border == bounds && fillRadius == borderRadius)
    }

    @Test func pixelClipRetainsFractionalEdgesAndClampsOffscreenBounds() {
        let fractional = PixelScissor(
            rect: Rect(10.75, 5.25, 20.5, 10.5), scale: 2, pixelWidth: 200, pixelHeight: 100)
        #expect(fractional.x == 21 && fractional.y == 10)
        #expect(fractional.width == 42 && fractional.height == 22)
        let offscreen = PixelScissor(
            rect: Rect(-10, -20, 1000, 1000), scale: 2, pixelWidth: 200, pixelHeight: 100)
        #expect(
            offscreen.x == 0 && offscreen.y == 0 && offscreen.width == 200
                && offscreen.height == 100)
        let empty = PixelScissor(
            rect: Rect(500, 500, 20, 20), scale: 2, pixelWidth: 200, pixelHeight: 100)
        #expect(empty.width == 0 && empty.height == 0)
    }
}
