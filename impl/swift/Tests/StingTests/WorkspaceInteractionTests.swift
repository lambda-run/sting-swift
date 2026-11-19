import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRender
import StingRuntime

struct WorkspaceInteractionTests {
    @Test func folderReferencePreservesSourceAndAvoidsDuplicates() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: file)
        let engine = try WorkspaceEngine()
        let machine = try #require(await engine.snapshot().localMachine)
        let source = try #require(
            try await engine.send(
                .create(
                    parentID: machine.id, title: "Folder", content: .directory(path: folder.path))))
        let workspace = try #require(
            try await engine.send(.create(parentID: nil, title: "Project", content: .workspace)))
        let link = try #require(
            try await engine.send(.linkFolder(sourceID: source, workspaceID: workspace)))
        #expect(link != source)
        try await engine.discover(source)
        let sourceChild = try #require(await engine.snapshot().children(of: source).first)
        try await engine.discover(link)
        #expect(await engine.snapshot().node(sourceChild.id)?.parentID == source)
        #expect(await engine.snapshot().children(of: link).first?.id != sourceChild.id)
        #expect(
            try await engine.send(.linkFolder(sourceID: source, workspaceID: workspace)) == link)
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(source)?.parentID == machine.id)
        #expect(snapshot.node(link)?.content == .project(path: folder.path))
        #expect(snapshot.children(of: workspace).count == 1)
        #expect(ResourceDrop.canLinkFolder(source, to: workspace, in: snapshot))
        #expect(!ResourceDrop.canMove(source, under: workspace, in: snapshot))
        _ = try await engine.send(.undo)
        #expect(await engine.snapshot().node(link) == nil)
        #expect(try String(contentsOf: file, encoding: .utf8) == "keep")
        await engine.shutdown()
    }

    @Test func breadcrumbsStayClickableAndFitNarrowViews() throws {
        let nodes = [
            ResourceNode(id: "work", title: "My workspace", content: .workspace),
            ResourceNode(
                id: "mac", parentID: "work", title: "A long computer name",
                content: .machine(host: .local)),
            ResourceNode(
                id: "folder", parentID: "mac", title: "Desktop",
                content: .directory(path: "/Desktop")),
            ResourceNode(
                id: "project", parentID: "folder", title: "sting",
                content: .project(path: "/Desktop/sting")),
        ]
        let items = WorkspaceBreadcrumbs.items(
            selectedID: "project", index: WorkspaceIndex(WorkspaceSnapshot(nodes: nodes)))
        #expect(items.map(\.id) == ["work", "mac", "folder", "project"])
        for width in [70.0, 180.0, 800.0] {
            var list = DisplayList(width: width, height: 30)
            WorkspaceBreadcrumbs.draw(items, in: Rect(0, 0, width, 24), into: &list)
            #expect(list.hits.last?.value == "project")
            #expect(list.hits.allSatisfy { $0.rect.x >= 0 && $0.rect.x + $0.rect.width <= width })
        }
    }

    @Test func folderViewsShowChildrenAndClosingSkipsDeletedBuffers() throws {
        let folder = ResourceNode(
            id: "folder", title: "Folder", content: .directory(path: "/Folder"))
        let file = ResourceNode(
            id: "file", parentID: folder.id, title: "file.txt",
            content: .artifact(path: "/Folder/file.txt"))
        let index = WorkspaceIndex(WorkspaceSnapshot(nodes: [folder, file]))
        var state = CanvasState()
        state.sidebar = false
        state.panes = .leaf(Pane(id: "pane", resourceID: folder.id))
        let list = WorkspaceLayout().draw(snapshot: .init(nodes: [folder, file]), state: state,
            width: 400, height: 300, frames: [:])
        #expect(
            list.hits.contains {
                $0.action == .select && $0.value == file.id
            })
        var pane = Pane(id: "pane", resourceID: folder.id)
        pane.open("deleted")
        pane.open(file.id)
        pane.activateTab(try #require(pane.tabs.first { $0.resourceID == "deleted" }).id)
        let removed = pane.removeUnavailableResources(in: index)
        #expect(removed)
        #expect(pane.resourceID == file.id)
        pane.closeTab(try #require(pane.tabs.first { $0.resourceID == folder.id }).id)
        #expect(pane.resourceID == file.id)
        pane.closeTab(try #require(pane.activeTabID))
        #expect(pane.tabs.isEmpty && pane.activeTabID == nil)
    }
}
