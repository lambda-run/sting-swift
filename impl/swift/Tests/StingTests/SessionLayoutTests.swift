import Foundation
import Testing
import StingProtocol
import StingRender

struct SessionLayoutTests {
    @Test func scrolledTranscriptOffersAnAccessibleReturnToLatestInsideItsBounds() throws {
        for width in [120.0, 300, 800] {
            let layout = SessionLayout(content: Rect(40, 80, width, 500), inputHeight: 112)
            var list = DisplayList(width: 900, height: 700)
            layout.drawFollowOutput(isFollowing: true, into: &list)
            #expect(list.hits.isEmpty)
            layout.drawFollowOutput(isFollowing: false, into: &list)
            let hit = try #require(list.hits.first)
            #expect(
                hit.action == .followOutput && hit.accessibility.label == "Jump to latest output")
            #expect(hit.rect.x >= layout.transcript.x && hit.rect.y >= layout.transcript.y)
            #expect(hit.rect.x + hit.rect.width <= layout.transcript.x + layout.transcript.width)
            #expect(hit.rect.y + hit.rect.height < layout.input.y)
            #expect(list.hit(x: hit.rect.x + 2, y: hit.rect.y + 2)?.action == .followOutput)
        }
    }
    @Test func inputDividerDragKeepsGrabOffsetAndBothSurfacesUsable() {
        let content = Rect(40, 80, 700, 500)
        let layout = SessionLayout(content: content, inputHeight: 112)
        let grabOffset = -5.0
        #expect(layout.dividerHitRect.contains(390, layout.input.y + grabOffset))
        #expect(!layout.dividerHitRect.contains(390, layout.input.y + 1))
        #expect(
            layout.resizedInputHeight(
                draggingTo: layout.input.y + grabOffset,
                grabOffset: grabOffset) == 112)
        #expect(
            layout.resizedInputHeight(
                draggingTo: layout.input.y - 60 + grabOffset,
                grabOffset: grabOffset) == 172)
        #expect(layout.resizedInputHeight(draggingTo: -1_000, grabOffset: grabOffset) == 420)
        #expect(
            layout.resizedInputHeight(draggingTo: 1_000, grabOffset: grabOffset)
                == SessionLayout.inputHeight)
        #expect(
            SessionLayout.clampedInputHeight(
                300, contentHeight: 150,
                minimumInputHeight: 112) == 112)
        #expect(SessionLayout.clampedInputHeight(300, contentHeight: 50) == 50)
        #expect(
            SessionLayout.clampedInputHeight(.nan, contentHeight: 500) == SessionLayout.inputHeight)

        var display = DisplayList(width: 700, height: 500)
        layout.drawDividerHandle(active: true, into: &display)
        #expect(display.commands.count == 1)
    }

    @Test func embeddedInputSharesThePaneAndDoesNotPaintAnotherGlassLayer() {
        let content = Rect(40, 80, 700, 500)
        let layout = SessionLayout(content: content, inputHeight: SessionLayout.inputHeight)
        #expect(layout.input.y == layout.transcript.y + layout.transcript.height)
        #expect(layout.input.y + layout.input.height == content.y + content.height)
        #expect(layout.input.x == content.x && layout.input.width == content.width)
        var embedded = DisplayList(width: 700, height: 112)
        SessionLayout.drawInputBackground(in: layout.input, docked: true, into: &embedded)
        #expect(embedded.commands.isEmpty)
        SessionLayout.drawInputBackground(in: layout.input, docked: false, into: &embedded)
        #expect(embedded.commands.count == 1)
        let tiny = SessionLayout(content: Rect(0, 0, 400, 50), inputHeight: 112)
        #expect(tiny.transcript.height == 0 && tiny.input.height == 50)
    }

    @Test func scrollClampsAfterResizeAndContentShrink() {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let message = ResourceNode(
            id: "reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: String(repeating: "A line\n", count: 80)))
        let snapshot = WorkspaceSnapshot(nodes: [root, message])
        let notebook = Notebook(root: root, snapshot: snapshot)
        let viewport = SessionLayout(content: Rect(0, 0, 500, 500), inputHeight: 112).transcript
        let end = notebook.scrollOffset(1_000_000, in: viewport)
        #expect(end == notebook.height(width: 500) - viewport.height)
        #expect(notebook.scrollOffset(-5, in: viewport) == 0)
        let resized = Rect(0, 0, 500, notebook.height(width: 500) + 100)
        #expect(notebook.scrollOffset(end, in: resized) == 0)
        let short = ResourceNode(
            id: "short", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: "Done"))
        let next = Notebook(root: root, snapshot: WorkspaceSnapshot(nodes: [root, short]))
        #expect(next.scrollOffset(end, in: viewport) == 0)
        var display = DisplayList(width: 500, height: viewport.height)
        notebook.draw(snapshot: snapshot, in: viewport, scroll: 1_000_000, into: &display)
        #expect(display.textDocuments.last?.lines.last?.text == "A line")
    }

    @Test func legacyEmptyCompletedReplyIsVisible() {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let reply = ResourceNode(
            parentID: root.id, title: "Model", content: .message(role: .assistant, body: ""),
            status: .complete)
        let snapshot = WorkspaceSnapshot(nodes: [root, reply])
        var display = DisplayList(width: 500, height: 400)
        Notebook(root: root, snapshot: snapshot).draw(
            snapshot: snapshot, in: Rect(0, 0, 500, 400), scroll: 0, into: &display)
        #expect(
            display.textDocuments.contains(where: { $0.text.contains("No reply was returned") }))
    }

    @Test func audioAttachmentRemainsInlineAfterReloadAndDoesNotRepeatCellIdentity() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let recording = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString + ".caf")
        try Data().write(to: recording)
        defer { try? FileManager.default.removeItem(at: recording) }
        let audio = ResourceNode(
            id: "recording", title: "Recording", content: .artifact(path: recording.path))
        var first = ResourceNode(
            id: "first", parentID: root.id, title: "First",
            content: .message(role: .user, body: "Hello"))
        first.contextIDs = [audio.id, audio.id]
        var second = ResourceNode(
            id: "second", parentID: root.id, title: "Second",
            content: .message(role: .user, body: "Again"))
        second.contextIDs = [audio.id]
        let source = WorkspaceSnapshot(nodes: [root, audio, first, second])
        let snapshot = try JSONDecoder().decode(
            WorkspaceSnapshot.self, from: JSONEncoder().encode(source))
        let notebook = Notebook(root: root, snapshot: snapshot)
        #expect(Set(notebook.cells.map { $0.node.id }).count == notebook.cells.count)
        var display = DisplayList(width: 500, height: 1000)
        notebook.draw(snapshot: snapshot, in: Rect(0, 0, 500, 1000), scroll: 0, into: &display)
        #expect(
            display.hits.filter { $0.action == .audioPlayback && $0.value == audio.id }.count == 2)
        _ = Notebook(root: root, snapshot: snapshot, previous: notebook)
    }
}
