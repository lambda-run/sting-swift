import Foundation
import Testing
import StingProtocol
import StingRender
import StingRuntime
import StingProviders

struct SelectionAndBrowseTests {
    @Test func scopedTreeUsesWorkspaceExpansionFilteringAndSort() {
        let outside = ResourceNode(id: "outside", title: "Other workspace", content: .workspace)
        let root = ResourceNode(id: "root", parentID: outside.id, title: "Project", content: .project(path: "/project"))
        let folder = ResourceNode(id: "src", parentID: root.id, title: "src", content: .folder)
        let file = ResourceNode(id: "file", parentID: folder.id, title: "main.swift",
            content: .artifact(path: "/project/src/main.swift"))
        let readme = ResourceNode(id: "readme", parentID: root.id, title: "README.md",
            content: .artifact(path: "/project/README.md"))
        let hidden = ResourceNode(id: "hidden", parentID: folder.id, title: ".env",
            content: .artifact(path: "/project/src/.env"))
        let snapshot = WorkspaceSnapshot(nodes: [outside, root, folder, file, readme, hidden])
        let layout = WorkspaceLayout()
        var state = CanvasState()
        #expect(layout.rows(snapshot: snapshot, state: state, rootID: root.id).map { $0.0.id }
            == ["root", "src", "readme"])
        state.expanded.insert(folder.id)
        let rows = layout.rows(snapshot: snapshot, state: state, rootID: root.id)
        #expect(rows.map { $0.0.id } == ["root", "src", "file", "readme"])
        #expect(rows.map { $0.1 } == [0, 1, 2, 1])
        state.collapsed.insert(root.id)
        #expect(layout.rows(snapshot: snapshot, state: state, rootID: root.id).map { $0.0.id } == ["root"])
        state.collapsed = []
        state.showHiddenFiles = true
        #expect(layout.rows(snapshot: snapshot, state: state, rootID: root.id).contains { $0.0.id == hidden.id })
        state.resourceSortField = .name
        #expect(layout.rows(snapshot: snapshot, state: state, rootID: root.id).map { $0.0.id }
            == ["root", "readme", "src", "hidden", "file"])
        state.query = "main.swift"
        #expect(layout.rows(snapshot: snapshot, state: state, rootID: root.id).map { $0.0.id }
            == ["root", "src", "file"])
    }

    @Test func folderAndWorkspaceViewsShareRowsMetricsAndHitTargets() throws {
        for content in [NodeContent.folder, .workspace, .directory(path: "/tmp"), .project(path: "/tmp")] {
            let parent = ResourceNode(id: "parent", title: "Outside", content: .workspace)
            let root = ResourceNode(id: "root", parentID: parent.id, title: "Project", content: content)
            let folder = ResourceNode(id: "folder", parentID: root.id, title: "Sources", content: .folder)
            let child = ResourceNode(id: "child", parentID: folder.id, title: "main.swift",
                content: .artifact(path: "/tmp/main.swift"), metrics: Metrics(tokens: 123))
            let full = WorkspaceSnapshot(nodes: [parent, root, folder, child])
            var detachedRoot = root
            detachedRoot.parentID = nil
            let detached = WorkspaceSnapshot(nodes: [detachedRoot, folder, child])
            var state = CanvasState()
            state.sidebar = false
            state.expanded = [root.id, folder.id]
            state.selectedID = child.id
            state.treeColumnDividers = true
            state.panes = .leaf(Pane(id: "pane", resourceID: root.id))
            let scoped = WorkspaceLayout().draw(snapshot: full, state: state,
                width: 1200, height: 600, frames: [:])
            let projection = TreeProjection(rows: WorkspaceLayout().rows(
                snapshot: full, state: state, rootID: root.id))
            let cached = WorkspaceLayout().draw(snapshot: full, state: state,
                width: 1200, height: 600, frames: [:], scopedProjections: [root.id: projection])
            state.panes = .leaf(Pane(id: "pane", tab: PaneTab(resourceID: nil, content: .tree, navigationMode: .tree)))
            let global = WorkspaceLayout().draw(snapshot: detached, state: state,
                width: 1200, height: 600, frames: [:])
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            #expect(try encoder.encode(scoped.commands) == encoder.encode(cached.commands))
            #expect(try encoder.encode(scoped.hits) == encoder.encode(cached.hits))
            let treeHits: (DisplayList) -> [HitRegion] = { $0.hits.filter { $0.action == .select || $0.action == .expand } }
            #expect(try encoder.encode(treeHits(scoped)) == encoder.encode(treeHits(global)))
            let top = try #require(treeHits(scoped).first?.rect.y)
            let bottom = try #require(treeHits(scoped).last.map { $0.rect.y + $0.rect.height })
            let body: (DisplayList) -> [DrawCommand] = { list in
                list.commands.filter { command in
                    switch command {
                    case .rightText(let rect, _, _, _, _): return rect.y >= top && rect.y < bottom
                    case .line(_, let y, _, _, _, _): return y >= top && y < bottom
                    default: return false
                    }
                }
            }
            #expect(try encoder.encode(body(scoped)) == encoder.encode(body(global)))
            #expect(treeHits(scoped).contains { $0.action == .select && $0.value == child.id })
            #expect(!treeHits(scoped).contains { $0.value == parent.id })
        }
    }

    @Test func scopedTreeKeepsItsOwnScrollAndSharesExpansion() {
        let root = ResourceNode(id: "root", title: "Project", content: .folder)
        let index = WorkspaceIndex(.init(nodes: [root]))
        let pane = Pane(id: "scope", resourceID: root.id)
        var state = CanvasState()
        state.panes = .leaf(pane)
        state.treeScroll = 40
        #expect(state.showsTree(in: pane, index: index))
        #expect(state.isExpanded(root, rootID: ResourceTreeScope.root(for: pane, index: index)))
        state.setTreeScroll(128, in: pane)
        #expect(state.treeScroll(in: pane) == 128 && state.treeScroll == 40)
        #expect(state.panes.leaves.first?.activeTab?.scroll == 128)
        state.collapsed.insert(root.id)
        #expect(!state.isExpanded(root, rootID: root.id))
    }

    @Test func scrolledWorkspaceTreeKeepsMetricColumnsMultiSelectionAndRowTargets() throws {
        let root = ResourceNode(id: "root", title: "Workspace", content: .workspace)
        let folders = (0..<50).map { (row: Int) in
            ResourceNode(id: "folder-\(row)", parentID: root.id, title: "Folder \(row)",
                content: .directory(path: "/tmp/folder-\(row)"), metrics: Metrics(tokens: row))
        }
        let snapshot = WorkspaceSnapshot(nodes: [root] + folders)
        let index = WorkspaceIndex(snapshot), engine = WorkspaceLayout()
        var state = CanvasState()
        state.sidebar = false
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        state.treeScroll = 25 * WorkspaceStyle.rowHeight
        let projection = TreeProjection(rows: engine.rows(snapshot: snapshot, state: state, index: index))
        let order = projection.rows.map { $0.0.id }
        var selection = RowSelection()
        selection.select("folder-1", gesture: .replace, visible: order)
        selection.select("folder-24", gesture: .extend, visible: order)
        selection.select("folder-25", gesture: .toggle, visible: order)
        #expect(selection.ids.count == 25)
        state.selectedIDs = selection.ids
        state.selectedID = selection.focus
        let display = engine.draw(snapshot: snapshot, state: state, width: 1100, height: 240,
            frames: [:], index: index, projection: projection)
        let rows = display.hits.filter { $0.action == .select }
        #expect(rows.count <= 7 && !rows.contains { $0.value == "folder-1" })
        for id in ["folder-24", "folder-25"] {
            let row = try #require(rows.first { $0.value == id })
            let disclosure = try #require(display.hits.first { $0.action == .expand && $0.value == id })
            #expect(row.accessibilityLabel?.contains(", selected") == true)
            #expect(display.hit(x: disclosure.rect.x + 1, y: disclosure.rect.y + 1)?.value == id)
            #expect(display.hit(x: disclosure.rect.x + 1, y: disclosure.rect.y + 1)?.action == .expand)
            #expect(display.hit(x: row.rect.x + 300, y: row.rect.y + 4)?.action == .select)
        }
        #expect(display.commands.contains { command in
            if case .rightText(_, "25 tokens", _, _, _) = command { return true }
            return false
        })
    }

    @Test func sourceSelectionKeepsTabsUnicodeAndFullDocumentWhileScrolled() throws {
        let text = "\tlet face = \"🗡️\"\n" + String(repeating: "next line\n", count: 100)
        var list = DisplayList(width: 700, height: 100)
        SourceTextRenderer().draw(
            text: text, path: "a.swift", in: Rect(0, 0, 700, 100), scroll: 300, into: &list)
        let document = try #require(list.textDocuments.first)
        #expect(document.text == text)
        #expect(document.lines.first!.start > 0)
        var selection = TextSelection(document: document, offset: 0)
        selection.focus = text.utf16.count
        #expect(selection.selectedText == text)
        selection.anchor = 6
        selection.focus = 0
        #expect(selection.selectedText == "\tlet f")
        let expanded = SourceTextRenderer.expandedSelectionLine("\ta🗡️")
        #expect(expanded.text == "    a🗡️")
        let line = SelectableLine(
            rect: Rect(0, 0, 100, 20), text: expanded.text, start: 0, size: 12, mono: true,
            offsets: expanded.offsets)
        #expect(line.documentOffset(at: 4) == 1)
        #expect(line.documentOffset(at: expanded.text.utf16.count) == "\ta🗡️".utf16.count)
    }
    @Test func renderedMarkdownHasCopyableTextAndPaneSpecificIdentity() throws {
        let node = ResourceNode(
            id: "note", title: "Note", content: .note(body: "# Hello\n\n- world"))
        var state = CanvasState()
        state.sidebar = false
        state.panes = .split(
            .horizontal, 0.5, .leaf(Pane(id: "one", resourceID: node.id)),
            .leaf(Pane(id: "two", resourceID: node.id)))
        let frame = WorkspaceLayout().draw(
            snapshot: .init(nodes: [node]), state: state, width: 900, height: 400, frames: [:])
        #expect(frame.textDocuments.count == 2)
        #expect(Set(frame.textDocuments.map(\.id)).count == 2)
        #expect(frame.textDocuments[0].text.contains("Hello\n\n• world"))
    }
    @Test func hiddenToggleFiltersFilesystemRowsWithoutRemovingData() {
        let root = ResourceNode(id: "root", title: "Root", content: .workspace)
        var hidden = ResourceNode(
            id: "hidden", parentID: root.id, title: ".env", content: .artifact(path: "/tmp/.env"))
        hidden.isHidden = true
        let visible = ResourceNode(
            id: "visible", parentID: root.id, title: "main.swift",
            content: .artifact(path: "/tmp/main.swift"))
        let snapshot = WorkspaceSnapshot(nodes: [root, hidden, visible])
        var state = CanvasState()
        #expect(
            WorkspaceLayout().rows(snapshot: snapshot, state: state).map { $0.0.id } == [
                "root", "visible",
            ])
        state.showHiddenFiles = true
        #expect(WorkspaceLayout().rows(snapshot: snapshot, state: state).count == 3)
        #expect(snapshot.nodes.count == 3)
    }
    @Test func filesystemProjectionDoesNotCollideWithProjectShortcut() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try "hello".write(
            to: directory.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        let configuration = LocalBrowsingConfiguration(includedDirectories: ["~"])
        let root = try #require(
            LocalFilesProvider.roots(
                home: directory, parentID: "machine", configuration: configuration
            ).first)
        let project = ResourceNode(
            id: "project", title: "Project", content: .project(path: directory.path))
        let mountChildren = try await LocalFilesProvider().children(of: root)
        let projectChildren = try await LocalFilesProvider().children(of: project)
        #expect(mountChildren[0].id != projectChildren[0].id)
        #expect(mountChildren[0].filePath == projectChildren[0].filePath)
    }
    @Test func globalDraftHasNoReferenceAndLsRemainsShell() throws {
        var context = ComposerDraftContext()
        let first = context.follow(
            parentID: "old", reference: .init(id: "old", title: "Old chat"),
            draft: NSAttributedString(string: ""), hasAttachments: false)
        let initial = try #require(first)
        let empty = context.follow(
            parentID: nil, reference: nil, draft: initial, hasAttachments: false)
        let global = try #require(empty)
        #expect(global.string.isEmpty && context.parentID == nil)
        #expect(InputRouter.route("ls", directory: "/") == .shell)
        #expect(InputRouter.route("what is this?", directory: "/") == .model)
    }
    @Test func resourceDropRejectsCyclesAndPhysicalFileMoves() {
        let root = ResourceNode(id: "root", title: "Workspace", content: .workspace)
        let chat = ResourceNode(
            id: "chat", parentID: root.id, title: "Chat", content: .conversation)
        let child = ResourceNode(
            id: "child", parentID: chat.id, title: "Reply",
            content: .message(role: .assistant, body: "Hello"))
        let other = ResourceNode(
            id: "other", parentID: root.id, title: "Other", content: .conversation)
        let file = ResourceNode(
            id: "file", parentID: root.id, title: "File", content: .artifact(path: "/tmp/file"))
        let snapshot = WorkspaceSnapshot(nodes: [root, chat, child, other, file])
        #expect(ResourceDrop.canMove(chat.id, under: other.id, in: snapshot))
        #expect(!ResourceDrop.canMove(chat.id, under: child.id, in: snapshot))
        #expect(!ResourceDrop.canMove(chat.id, under: chat.id, in: snapshot))
        #expect(!ResourceDrop.canMove(chat.id, under: root.id, in: snapshot))
        #expect(!ResourceDrop.canMove(file.id, under: chat.id, in: snapshot))
        #expect(!ResourceDrop.canMove(root.id, under: other.id, in: snapshot))
    }
}
