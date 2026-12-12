import Foundation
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

    @Test func treePreviewUsesMostRecentlyFocusedOtherContentPane() throws {
        let file = ResourceNode(id: "file", title: "Source", content: .textFile(path: "/a", body: ""))
        let chat = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let folder = ResourceNode(id: "folder", title: "Folder", content: .folder)
        let index = WorkspaceIndex(.init(nodes: [file, chat, folder]))
        let source = Pane(id: "tree", content: .tree)
        let empty = Pane(id: "empty")
        let scoped = pane("folder-tab", [folder])
        let editor = pane("editor", [file])
        let conversation = pane("conversation", [chat])
        var canvas = CanvasState()
        canvas.panes = layout([source, scoped, editor, empty, conversation])
        for pane in [editor, conversation, scoped, source] { canvas.activePane = pane.id }
        func browse(_ id: String, excluding: Set<String> = []) -> ResourceOpenPlan {
            ResourceOpenPlan.resolve(in: canvas.panes, resourceID: id, active: source.id,
                last: nil, preview: true, excluding: excluding, index: index,
                browsingFrom: source.id, focusHistory: canvas.paneFocusHistory)
        }
        let saved = try JSONEncoder().encode(PaneLayoutMemory(state: canvas))
        canvas = CanvasState()
        try JSONDecoder().decode(PaneLayoutMemory.self, from: saved).restore(into: &canvas)
        #expect(browse(file.id) == .reuse(conversation.id))
        #expect(browse(folder.id) == .unavailable)
        #expect(browse(file.id, excluding: [conversation.id]) == .reuse(editor.id))
        canvas.panes = try #require(canvas.panes.removing(conversation.id))
        #expect(browse(file.id) == .reuse(editor.id))
        #expect(browse(file.id, excluding: [editor.id]) == .reuse(empty.id))
        canvas.panes = layout([source, scoped])
        #expect(browse(file.id) == .splitPreview(source.id))
        canvas.panes = .empty
        #expect(browse(file.id) == .unavailable)
    }

    @Test func keepingAnAutomaticPreviewPromotesItsPane() throws {
        var pane = Pane()
        pane.isAutomaticPreviewPane = true
        pane.open("a", preview: true)
        pane.open("b", preview: true)
        #expect(pane.tabs.count == 1 && pane.isAutomaticPreviewPane)
        pane = try JSONDecoder().decode(Pane.self, from: JSONEncoder().encode(pane))
        #expect(pane.isAutomaticPreviewPane)
        pane.keepTab(try #require(pane.activeTabID))
        pane.open("c", preview: true)
        #expect(!pane.isAutomaticPreviewPane && pane.tabs.count == 2)
    }

    @Test func compatiblePanesPreferTheSameProjectAndClosestDirectory() {
        let project = ResourceNode(id: "project", title: "Project", content: .project(path: "/work/project"))
        let other = ResourceNode(id: "other", title: "Other", content: .project(path: "/work/other"))
        func file(_ id: String, parent: ResourceNode, path: String) -> ResourceNode {
            ResourceNode(id: id, parentID: parent.id, title: id, content: .textFile(path: path, body: ""))
        }
        let far = file("far", parent: other, path: "/work/other/lib/a.swift")
        let near = file("near", parent: project, path: "/work/project/test/a.swift")
        let closest = file("closest", parent: project, path: "/work/project/lib/a.swift")
        let next = file("next", parent: project, path: "/work/project/lib/nested/b.swift")
        let index = WorkspaceIndex(.init(nodes: [project, other, far, near, closest, next]))
        let source = Pane(id: "tree", content: .tree)
        let tree = layout([source, pane("far", [far]), pane("near", [near]), pane("closest", [closest])])

        for (excluded, pane) in [(Set<String>(), "closest"), (["closest"], "near")] {
            #expect(ResourceOpenPlan.resolve(
                in: tree, resourceID: next.id, active: source.id, last: "far", preview: false,
                excluding: excluded, index: index) == .reuse(pane))
        }
    }

    @Test func terminalsRouteToTerminalPanesUsingTheirWorkingDirectory() {
        func terminal(_ id: String, directory: String) -> ResourceNode {
            var node = ResourceNode(id: id, title: "Terminal", content: .process(command: "bash"))
            node.execution = .init(targetID: nil, directory: directory, isSession: true)
            return node
        }
        let chat = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let remoteFolder = terminal("other", directory: "/work/other")
        let shell = terminal("shell", directory: "/work/project/src")
        let next = terminal("next", directory: "/work/project/src")
        let index = WorkspaceIndex(.init(nodes: [chat, remoteFolder, shell, next]))
        var current = pane("shell", [chat])
        current.open(shell.id, preview: true)
        let tree = layout([
            Pane(id: "tree", content: .tree), pane("chat", [chat]),
            pane("other", [remoteFolder]), current,
        ])
        for origin in [nil, "tree"] {
            #expect(ResourceOpenPlan.resolve(
                in: tree, resourceID: next.id, active: "chat", last: "other",
                preview: origin != nil, index: index, browsingFrom: origin, focusHistory: ["other"])
                == .reuse(origin == nil ? "shell" : "other"))
        }
    }
}
