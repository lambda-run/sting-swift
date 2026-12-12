import Testing
import StingProtocol
import StingRender

@Suite struct PaneHeaderLayoutTests {
    @Test func markupPreviewOwnsItsHeaderHit() throws {
        let files: [(String, ResourceViewKind, Bool, String?)] = [
            ("index.HTML", .automatic, false, "Preview HTML"),
            ("index.htm", .text, true, "Preview HTML"),
            ("README.md", .automatic, false, "Show Markdown source"),
            ("README.md", .text, false, "Preview Markdown"),
            ("README.markdown", .automatic, true, "Preview Markdown"),
            ("main.swift", .text, false, nil),
        ]
        for (path, view, editing, label) in files {
            let node = ResourceNode(id: "file", title: path, content: .textFile(path: path, body: "# Hello"))
            let snapshot = WorkspaceSnapshot(nodes: [node])
            var pane = Pane(id: "reader", resourceID: node.id)
            pane.view = view
            var state = CanvasState()
            state.sidebar = false
            if editing { state.editing[pane.id] = node.id }
            for placement in [TabPlacement.horizontal, .vertical] {
                pane.tabPlacement = placement
                state.panes = .leaf(pane)
                for width in [180.0, 700] {
                    let list = WorkspaceLayout().draw(snapshot: snapshot, state: state,
                        width: width, height: 400, frames: [:])
                    let hit = list.hits.first { $0.action == .markupPreview }
                    #expect(hit?.accessibility.label == label)
                    if label != nil {
                        let button = try #require(hit)
                        #expect(PaneControlTarget.decode(button.value) == PaneControlTarget(pane.id, node.id))
                        #expect(list.hit(x: button.rect.x + button.rect.width / 2,
                            y: button.rect.y + button.rect.height / 2)?.action == .markupPreview)
                    }
                }
            }
        }
    }

    @Test func closingCannotBeginAPaneDrag() {
        for width in [80.0, 180, 440, 1200] {
            let surface = Rect(17.5, 31.5, width, 300)
            let header = PaneHeaderLayout(surface: surface)
            let closeX = header.closeTarget.x + header.closeTarget.width / 2
            let closeY = header.closeTarget.y + header.closeTarget.height / 2
            #expect(header.grip.x + header.grip.width <= header.number.x)
            #expect(header.number.x + header.number.width <= header.dragTarget.x)
            #expect(header.number.x + header.number.width <= header.tabs.x)
            #expect(!header.dragTarget.contains(closeX, closeY))
            #expect(header.title.x + header.title.width <= header.closeTarget.x)
            #expect(header.closeIcon.x + header.closeIcon.width / 2 == closeX)
            #expect(header.closeIcon.y + header.closeIcon.height / 2 == closeY)
            #expect(header.closeTarget.y >= surface.y)
            #expect(
                header.closeTarget.y + header.closeTarget.height <= surface.y
                    + WorkspaceStyle.paneHeaderHeight)
        }
    }
}
