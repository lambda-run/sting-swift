import Testing
import StingProtocol
import StingRender

struct ResourceOpenPlanTests {
    private func layout(_ panes: [Pane]) -> PaneTree {
        panes.dropFirst().reduce(.leaf(panes[0])) { .split(.vertical, 0.5, $0, .leaf($1)) }
    }
    private func pane(_ id: String, _ resources: [ResourceNode]) -> Pane {
        var pane = Pane(id: id)
        for resource in resources { pane.open(resource.id) }
        return pane
    }

    @Test func opensPreferPanesContainingTheSameKindOfContent() {
        let folders = (0..<3).map { ResourceNode(id: "folder\($0)", title: "Folder", content: .directory(path: "/tmp/\($0)")) }
        let texts = (0..<3).map { ResourceNode(id: "text\($0)", title: "Text", content: .textFile(path: "/tmp/\($0).swift", body: "")) }
        let image = ResourceNode(id: "image", title: "Image", content: .artifact(path: "/tmp/old.png"))
        let chat = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let additions = [
            ResourceNode(id: "newFolder", title: "New folder", content: .directory(path: "/tmp/new")),
            ResourceNode(id: "newText", title: "New text", content: .artifact(path: "/tmp/new.swift")),
            ResourceNode(id: "newImage", title: "New image", content: .artifact(path: "/tmp/new.PNG")),
            ResourceNode(id: "newChat", title: "New chat", content: .conversation),
        ]
        let index = WorkspaceIndex(WorkspaceSnapshot(nodes: folders + texts + [image, chat] + additions))
        let tree = layout([pane("trees", folders), pane("buffers", texts), pane("images", [image]), pane("chats", [chat])])
        for preview in [true, false] {
            for (resource, expected) in zip(additions, ["trees", "buffers", "images", "chats"]) {
                #expect(ResourceOpenPlan.resolve(in: tree, resourceID: resource.id,
                    active: "buffers", last: "trees", preview: preview, index: index) == .reuse(expected))
            }
        }
    }

    @Test func dedicatedPaneBeatsMixedPaneAndPreviewsDoNotChangeItsPurpose() {
        let image = ResourceNode(id: "image", title: "Image", content: .artifact(path: "/tmp/a.jpg"))
        let text = ResourceNode(id: "text", title: "Text", content: .note(body: "Text"))
        let next = ResourceNode(id: "next", title: "Next", content: .artifact(path: "/tmp/b.jpg"))
        let index = WorkspaceIndex(WorkspaceSnapshot(nodes: [image, text, next]))
        let mixed = pane("mixed", [text, image])
        var images = pane("images", [image])
        images.open(text.id, preview: true)
        let tree = layout([mixed, images])
        #expect(ResourceOpenPlan.resolve(in: tree, resourceID: next.id, active: "mixed",
            last: nil, preview: true, index: index) == .reuse("images"))
        #expect(ResourceOpenPlan.resolve(in: tree, resourceID: next.id, active: "mixed",
            last: nil, preview: true, excluding: ["images"], index: index) == .reuse("mixed"))
        #expect(ResourceOpenPlan.resolve(in: tree, resourceID: text.id, active: "mixed",
            last: nil, preview: true, index: index) == .reuse("mixed"))
    }

    @Test func unfamiliarContentUsesContentPaneAndExplicitViewsKeepTheirType() {
        let folder = ResourceNode(id: "folder", title: "Folder", content: .folder)
        let text = ResourceNode(id: "text", title: "Text", content: .note(body: "Text"))
        let binary = ResourceNode(id: "binary", title: "Binary", content: .artifact(path: "/tmp/a.bin"))
        let chat = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let index = WorkspaceIndex(WorkspaceSnapshot(nodes: [folder, text, binary, chat]))
        let tree = layout([pane("trees", [folder]), pane("buffers", [text]), pane("bytes", [binary])])
        #expect(ResourceOpenPlan.resolve(in: tree, resourceID: chat.id, active: "trees",
            last: "buffers", preview: true, index: index) == .reuse("buffers"))
        #expect(ResourceOpenPlan.resolve(in: tree, resourceID: text.id, view: .hex,
            active: "trees", last: "buffers", preview: false, index: index) == .reuse("bytes"))
    }

    @Test func emptyWorkspaceOffersAnExplicitWayBack() {
        var state = CanvasState()
        state.panes = .empty
        state.sidebar = false
        let list = WorkspaceLayout().draw(snapshot: .init(), state: state,
            width: 1000, height: 700, frames: [:])
        #expect(list.hits.contains { $0.action == .browseResources })
        #expect(state.panes.leaves.isEmpty)
    }
    @Test func selectionNeverCreatesAPaneWhenOnlyTreeAndChatExist() {
        let tree = PaneTree.split(
            .vertical, 0.5,
            .leaf(Pane(id: "tree", content: .tree)),
            .leaf(Pane(id: "chat", resourceID: "conversation")))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "/", active: "tree",
                last: "chat", preview: true, excluding: ["chat"]) == .reuse("tree"))
        #expect(tree.leaves.count == 2)
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "/", active: "tree",
                last: "chat", preview: false) == .reuse("chat"))
    }

    @Test func explicitOpenReusesTreeOrEmptyPaneAndOnlyInitializesAnEmptyLayout() {
        let tree = PaneTree.leaf(Pane(id: "tree", content: .tree))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "file", active: "tree",
                last: nil, preview: false) == .reuse("tree"))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "file", active: "tree",
                last: nil, preview: true) == .reuse("tree"))
        #expect(
            ResourceOpenPlan.resolve(
                in: .empty, resourceID: "file", active: "",
                last: nil, preview: false) == .initialPane)
        #expect(
            ResourceOpenPlan.resolve(
                in: .empty, resourceID: "file", active: "",
                last: nil, preview: true) == .initialPane)
    }

    @Test func existingMatchingTabWinsAndProtectedPanesStayUntouched() {
        var background = Pane(id: "background", resourceID: "file")
        background.open("other")
        let active = Pane(id: "active", resourceID: "current")
        let tree = PaneTree.split(.horizontal, 0.5, .leaf(active), .leaf(background))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "file", active: "active",
                last: nil, preview: true) == .reuse("background"))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "file", active: "active",
                last: nil, preview: true, excluding: ["background"]) == .reuse("active"))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "file", active: "active",
                last: nil, preview: true, excluding: ["background", "active"]) == .unavailable)
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "file", view: .hex,
                active: "active", last: nil, preview: false) == .reuse("active"))
    }
}
