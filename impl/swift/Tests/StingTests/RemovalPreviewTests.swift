import Testing
import StingProtocol
import StingRender

struct RemovalPreviewTests {
    @Test func reviewShowsActualNamesPathsAndExpandableContents() throws {
        let folder = ResourceNode(id: "folder", title: "Reports", content: .directory(path: "/tmp/reports"))
        let child = ResourceNode(id: "child", parentID: folder.id, title: "audit.md", content: .artifact(path: "/tmp/reports/audit.md"))
        let file = ResourceNode(id: "file", title: "notes.txt", content: .artifact(path: "/tmp/notes.txt"))
        let chat = ResourceNode(id: "chat", title: "Review conversation", content: .conversation)
        let snapshot = WorkspaceSnapshot(nodes: [folder, child, file, chat])
        let plan = try RemovalSelection(ids: [folder.id, file.id, chat.id], snapshot: snapshot)
        var preview = RemovalPreview(RemovalPrompt(selection: plan, snapshot: snapshot))
        #expect(preview.tree.visibleNodeIDs == [folder.id, file.id, chat.id])
        var list = DisplayList(width: 460, height: 400)
        let bounds = Rect(24, 60, 412, 200)
        preview.draw(in: bounds, at: 0, into: &list)
        let labels = list.hits.compactMap(\.accessibility.label).joined(separator: "\n")
        #expect(labels.contains("notes.txt — /tmp/notes.txt"))
        #expect(labels.contains("Reports — /tmp/reports") && labels.contains("Review conversation"))
        #expect(!labels.contains("3 selected items"))
        let expanded = preview.activate(preview.tree.rowID(folder.id, prefix: "removal"), at: 1)
        #expect(expanded)
        #expect(preview.tree.visibleNodeIDs == [folder.id, child.id, file.id, chat.id])
        list = DisplayList(width: 460, height: 400)
        preview.draw(in: bounds, at: 1, into: &list)
        #expect(list.hits.contains { $0.accessibility.label?.contains("audit.md") == true })
        #expect(list.hits.allSatisfy { $0.action != .choice }) // Browsing cannot confirm deletion.
    }

    @Test func longReviewsScrollInsideTheirOwnViewport() throws {
        let files = (0..<100).map {
            ResourceNode(id: "file-\($0)", title: "File \($0)", content: .artifact(path: "/tmp/file-\($0).txt"))
        }
        let snapshot = WorkspaceSnapshot(nodes: files)
        let plan = try RemovalSelection(ids: files.map(\.id), snapshot: snapshot)
        var preview = RemovalPreview(RemovalPrompt(selection: plan, snapshot: snapshot))
        let bounds = Rect(24, 60, 300, 200)
        var list = DisplayList(width: 360, height: 400)
        preview.draw(in: bounds, at: 0, into: &list)
        preview.scroll(10_000, at: 1)
        preview.draw(in: bounds, at: 1, into: &list)
        let first = try #require(preview.tree.rect(for: "file-0"))
        #expect(first.y == bounds.y - preview.tree.maximumScroll)
        #expect(preview.tree.mountedNodeIDs.contains("file-99"))
        #expect(preview.tree.mountedNodeIDs.count < 30)
        #expect(list.hits.filter { $0.accessibility.only != true && $0.rect.height > 0 }.allSatisfy {
            $0.rect.y >= bounds.y && $0.rect.y + $0.rect.height <= bounds.y + bounds.height
        })
    }
}
