import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRender
import StingRuntime

struct WorkspaceInteractionTests {
    @Test func treeFileOpensAsATabInAnEmptyResourcePane() {
        let file = ResourceNode(id: "package", parentID: "folder", title: "Package.z",
            content: .artifact(path: "/zen-v3/zen-starter/Package.z"))
        let index = WorkspaceIndex(WorkspaceSnapshot(nodes: [file]))
        let ids = [file.id]
        var target = Pane(id: "pane-3")
        #expect(ResourceDrop.canOpen(ids, in: target, index: index))
        target.open(file.id)
        #expect(target.activeTab?.resourceID == file.id)
        target.open(file.id)
        #expect(target.tabs.count == 1)
        #expect(!ResourceDrop.canOpen(ids, in: Pane(content: .tree), index: index))
        #expect(!ResourceDrop.canOpen([file.id, "missing"], in: target, index: index))
    }

    @Test func contextClickUsesTheFullFolderRowWithoutTogglingIt() throws {
        let root = ResourceNode(id: "root", title: "Root", content: .project(path: "/Root"))
        let folder = ResourceNode(id: "folder", parentID: root.id, title: "Sources",
                                  content: .directory(path: "/Root/Sources"))
        let file = ResourceNode(id: "file", parentID: folder.id, title: "main.swift",
                                content: .artifact(path: "/Root/Sources/main.swift"))
        let snapshot = WorkspaceSnapshot(nodes: [root, folder, file])
        for pane in [Pane(id: "tree", content: .tree), Pane(id: "scoped", resourceID: root.id)] {
            for expanded in [false, true] {
                var state = CanvasState()
                state.sidebar = false
                state.panes = .leaf(pane)
                state.expanded = expanded ? [root.id, folder.id] : [root.id]
                state.selectedID = file.id
                var frame = WorkspaceLayout().draw(snapshot: snapshot, state: state,
                    width: 540, height: 400, frames: [:])
                let arrow = try #require(frame.hits.first { $0.action == .expand && $0.value == folder.id }).rect
                let row = try #require(frame.hits.first { $0.action == .select && $0.value == folder.id }).rect
                let y = arrow.y + arrow.height / 2
                #expect(frame.hit(x: arrow.x + 6, y: y)?.action == .expand)
                for x in [arrow.x + 6, arrow.x + 24, arrow.x + 52, row.x + 1, row.x + row.width - 1] {
                    for py in [arrow.y + 0.5, y, arrow.y + arrow.height - 0.5] {
                        let target = try #require(frame.resourceRow(x: x, y: py))
                        #expect(target.value == folder.id)
                        #expect(target.action == .select)
                    }
                }
                frame.hits.append(HitRegion(row, .closePane, pane.id))
                #expect(frame.resourceRow(x: arrow.x + 6, y: y) == nil)
            }
        }
    }

    @Test func aFolderDropTargetsTheFolderUnderThePointerOrTheOpenFolder() throws {
        let folder = ResourceNode(id: "folder", title: "Folder", content: .directory(path: "/Folder"))
        let nested = ResourceNode(
            id: "nested", parentID: folder.id, title: "Nested", content: .directory(path: "/Folder/Nested"))
        let group = ResourceNode(id: "group", parentID: folder.id, title: "Group", content: .folder)
        let file = ResourceNode(
            id: "file", parentID: folder.id, title: "File", content: .artifact(path: "/Folder/file.txt"))
        let index = WorkspaceIndex(.init(nodes: [folder, nested, group, file]))

        #expect(ResourceDrop.fileDestination(row: nested, scopedRoot: folder)?.id == nested.id)
        #expect(ResourceDrop.fileDestination(row: file, scopedRoot: folder)?.id == folder.id)
        #expect(ResourceDrop.fileDestination(row: group, scopedRoot: folder) == nil)
        #expect(ResourceDrop.fileDestination(row: file, scopedRoot: nil) == nil)
        #expect(ResourceDrop.canLinkFiles([file.id], to: group, index: index))
        #expect(!ResourceDrop.canLinkFiles([file.id], to: folder, index: index))
        let move = LocalFileDrop(source: .resources([file.id]), folderID: nested.id, copy: false)
        #expect(try move.entries(in: index).first?.destination.path == "/Folder/Nested/file.txt")
    }

    @Test func folderMovesRejectCyclesRootsRemoteNodesAndOverlappingSources() throws {
        let root = ResourceNode(id: "root", title: "Root", content: .project(path: "/Root"))
        let parent = ResourceNode(id: "parent", parentID: root.id, title: "Parent",
                                  content: .directory(path: "/Root/Parent"))
        let folder = ResourceNode(id: "folder", parentID: parent.id, title: "Folder",
                                  content: .directory(path: "/Root/Parent/Folder"))
        let child = ResourceNode(id: "child", parentID: folder.id, title: "Child",
                                 content: .directory(path: "/Root/Parent/Folder/Child"))
        let alias = ResourceNode(id: "alias", title: "Other view", content: child.content)
        let host = ResourceNode(id: "host", title: "Host", content: .machine(host: "remote"))
        let remote = ResourceNode(id: "remote", parentID: host.id, title: "Remote", content: root.content)
        let index = WorkspaceIndex(.init(nodes: [root, parent, folder, child, alias, host, remote]))
        let drop = try #require(ResourceDrop.moveUp(folder, in: index))
        #expect(try drop.entries(in: index).first?.destination.path == "/Root/Folder")
        #expect(ResourceDrop.moveUp(parent, in: index) == nil)
        for destination in [folder, parent, child, alias, remote] {
            let invalid = LocalFileDrop(source: .resources([folder.id]), folderID: destination.id, copy: false)
            #expect(throws: WorkspaceError.self) { try invalid.entries(in: index) }
        }
        for ids in [[alias.id], [remote.id], [folder.id, child.id]] {
            let invalid = LocalFileDrop(source: .resources(ids), folderID: root.id, copy: false)
            #expect(throws: WorkspaceError.self) { try invalid.entries(in: index) }
        }
        let copy = LocalFileDrop(source: .resources([folder.id]), folderID: root.id, copy: true)
        #expect(throws: WorkspaceError.self) { try copy.entries(in: index) }
    }

    @Test func remoteFilePathsCannotFallThroughToLocalFileDrops() throws {
        let machine = ResourceNode(id: "host", title: "SSH", content: .machine(host: "example"))
        let remote = ResourceNode(id: "remote", parentID: machine.id, title: "Remote",
            content: .artifact(path: "/remote/file.txt"))
        let folder = ResourceNode(id: "folder", title: "Local", content: .directory(path: "/Folder"))
        let index = WorkspaceIndex(.init(nodes: [machine, remote, folder]))
        let drop = LocalFileDrop(source: .resources([remote.id]), folderID: folder.id, copy: false)
        #expect(throws: WorkspaceError.self) { try drop.entries(in: index) }
    }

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
