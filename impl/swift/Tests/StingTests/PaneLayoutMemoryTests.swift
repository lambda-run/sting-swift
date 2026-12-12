import Foundation
import Testing
import StingProtocol
import StingRender

struct PaneLayoutMemoryTests {
    @Test func nestedGroupsKeepInnerAndWorkspaceSplitsSeparate() throws {
        let editor = Pane(id: "editor", resourceID: "source")
        let review = Pane(id: "review", resourceID: "notes")
        let terminal = Pane(id: "terminal")
        let group = PaneTree.leaf(editor).nesting(editor.id, groupID: "group")
            .splitting(editor.id, axis: .vertical, new: review)
            .nesting(review.id, groupID: "nested")
        let outside = try #require(group.outerGroup(containing: review.id))
        #expect(outside == "group")
        #expect(group.innerGroup(containing: review.id) == "nested")
        let layout = group.splitting(outside, axis: .horizontal, new: terminal)
        let rect = Rect(0, 0, 1100, 600)
        let frames = layout.frames(in: rect)
        let source = try #require(frames[editor.id])
        let sibling = try #require(frames[review.id])
        let topLevel = try #require(frames[terminal.id])
        #expect(source.y < sibling.y)
        #expect(source.x + source.width < topLevel.x)
        #expect(topLevel.y == rect.y)

        let dividers = layout.dividers(in: rect)
        #expect(dividers.map(\.path) == [[], [false]])
        let resized = layout.resizing(path: [false], fraction: 0.65)
        #expect((resized.frames(in: rect)[editor.id]?.height ?? 0) > source.height)

        var canvas = CanvasState()
        canvas.panes = resized
        canvas.activePane = editor.id
        let memory = PaneLayoutMemory(state: canvas)
        let saved = try JSONDecoder().decode(PaneLayoutMemory.self, from: JSONEncoder().encode(memory))
        try saved.validate()
        #expect(saved == memory)

        let engine = WorkspaceLayout()
        let rendered = engine.draw(snapshot: .init(), state: canvas, width: 1100, height: 600, frames: [:])
        #expect(rendered.hits.filter { $0.action == .ungroupPane }.map(\.value) == ["group", "nested"])
        let flattened = saved.panes.ungrouping("nested").ungrouping("group")
        #expect(flattened.leaves == [editor, review, terminal])
        #expect(flattened.innerGroup(containing: editor.id) == nil)
    }

    @Test func hiddenPanesRestoreTheirGroupBesideTheCorrectSibling() throws {
        let navigator = Pane(id: "nav", content: .navigation)
        let editor = Pane(id: "editor")
        let outside = Pane(id: "outside")
        let grouped = PaneTree.leaf(navigator).nesting(navigator.id, groupID: "inner")
            .splitting("inner", axis: .vertical, new: editor)
        let original = PaneTree.split(.horizontal, 0.5, .group(id: "outer", children: grouped), .leaf(outside))
        for hidden in [navigator.id, outside.id] {
            let (remaining, attachment) = try #require(PaneAttachment.detach(hidden, from: original))
            #expect(attachment.restore(in: remaining) == original)
        }
    }

    @Test func sidebarCanDockAtEveryEdgeAndSwapWithoutLosingPanes() {
        let navigation = Pane(id: "nav", content: .navigation)
        let resource = Pane(id: "main", resourceID: "document")
        let inspector = Pane(id: "inspect", content: .inspector)
        let original = PaneTree.split(
            .horizontal, 0.2, .leaf(navigation),
            .split(.vertical, 0.6, .leaf(resource), .leaf(inspector)))
        for position in [PaneDropPosition.left, .right, .top, .bottom, .center] {
            let moved = original.docking("nav", beside: "main", at: position)
            #expect(Set(moved.leaves.map(\.id)) == ["nav", "main", "inspect"])
            #expect(moved.leaves.first(where: { $0.id == "main" }) == resource)
            let frames = moved.frames(in: Rect(0, 0, 1200, 900))
            let a = frames["nav"]!, b = frames["main"]!
            switch position {
            case .left: #expect(a.x < b.x && a.y == b.y)
            case .right: #expect(a.x > b.x && a.y == b.y)
            case .top: #expect(a.y < b.y && a.x == b.x)
            case .bottom: #expect(a.y > b.y && a.x == b.x)
            case .center: #expect(moved == original.swapping("nav", with: "main"))
            }
        }
        #expect(original.docking("nav", beside: "nav", at: .left) == original)
        #expect(original.docking("nav", beside: "missing", at: .bottom) == original)
    }

    @Test func hiddenSidebarRestoresItsMovedLocationAcrossRelaunch() throws {
        var canvas = CanvasState()
        canvas.sidebar = false
        canvas.setNavigationVisible(true)
        canvas.panes = canvas.panes.docking("navigation", beside: "main", at: .bottom)
        let expected = canvas.panes
        canvas.activePane = "main"
        canvas.setNavigationVisible(false)
        var settings = UserSettings()
        settings.paneLayout = PaneLayoutMemory(state: canvas, inputHeights: ["main": 180])
        let decoded = try JSONDecoder().decode(
            UserSettings.self, from: JSONEncoder().encode(settings))
        var restored = CanvasState()
        let memory = try #require(decoded.paneLayout)
        memory.restore(into: &restored)
        #expect(restored.activePane == "main")
        #expect(memory.inputHeights["main"] == 180)
        #expect(!restored.panes.leaves.contains { $0.content == .navigation })
        restored.setNavigationVisible(true)
        #expect(restored.panes == expected)
        restored.setNavigationVisible(false)
        restored.panes = restored.panes.splitting("tree", axis: .horizontal, new: Pane(id: "extra"))
        restored.setNavigationVisible(true)
        #expect(restored.panes.leaves.contains { $0.id == "extra" })
        #expect(restored.panes.leaves.filter { $0.content == .navigation }.count == 1)
        #expect(
            try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8)).paneLayout == nil)
    }

    @Test func invalidMemoryIsRejected() {
        var canvas = CanvasState()
        canvas.panes = .split(.horizontal, 0.5, .leaf(Pane(id: "same")), .leaf(Pane(id: "same")))
        #expect(throws: (any Error).self) { try PaneLayoutMemory(state: canvas).validate() }
        canvas.panes = .leaf(Pane(id: "main"))
        #expect(throws: (any Error).self) {
            try PaneLayoutMemory(state: canvas, inputHeights: ["main": -1]).validate()
        }
    }

    @Test func sidebarHasOrdinaryPaneControlsAndClippedNavigationTargets() throws {
        var canvas = CanvasState()
        canvas.sidebar = false
        canvas.setNavigationVisible(true)
        canvas.panes = canvas.panes.docking("navigation", beside: "main", at: .top)
        let engine = WorkspaceLayout()
        let workspace = engine.workspaceRect(width: 900, height: 500, sidebar: false)
        let frames = canvas.panes.frames(in: workspace)
        let display = engine.draw(
            snapshot: .init(), state: canvas, width: 900, height: 500, frames: frames)
        #expect(display.hits.contains { $0.action == .paneDrag && $0.value == "navigation" })
        #expect(display.hits.contains { $0.action == .closePane && $0.value == "navigation" })
        let nav = try #require(frames["navigation"])
        for hit in display.hits where hit.action == .nav {
            #expect(hit.rect.y >= nav.y && hit.rect.y + hit.rect.height <= nav.y + nav.height)
        }
        #expect(PaneDropPosition.at(x: 1, y: 50, in: Rect(0, 0, 100, 100)) == .left)
        #expect(PaneDropPosition.at(x: 50, y: 50, in: Rect(0, 0, 100, 100)) == .center)
    }
}
