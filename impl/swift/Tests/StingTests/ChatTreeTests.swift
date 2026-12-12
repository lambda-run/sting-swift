import Foundation
import Testing
import StingProtocol
import StingRender

struct ChatTreeTests {
    @Test func messageLabelsUseContentsWithoutChangingStoredProviderTitle() {
        var reply = ResourceNode(
            title: "ChatGPT plan",
            content: .message(
                role: .assistant, body: "Here is the actual reply.\nIt has another line."),
            status: .complete)
        #expect(reply.displayTitle == "Here is the actual reply. It has another line.")
        #expect(reply.title == "ChatGPT plan")
        reply.content = .message(role: .assistant, body: "")
        reply.status = .running
        #expect(reply.displayTitle == "Writing reply…")
        reply.content = .message(role: .assistant, body: "Partial streamed reply")
        #expect(reply.displayTitle == "Partial streamed reply")
        reply.content = .message(role: .assistant, body: "")
        reply.modelTurns = [.init(role: .assistant, content: "Saved response")]
        #expect(reply.displayTitle == "Saved response")
        var tool = ResourceNode(
            title: "Read resource", content: .message(role: .tool, body: "Tool payload"))
        tool.actionCall = .init(id: "tool", name: "resource_read", arguments: [:])
        #expect(tool.displayTitle == "Read resource")
        #expect(
            ResourceNode(title: "Workspace orchestrator", content: .conversation).displayTitle
                == "Workspace orchestrator")
    }

    private func fixture() -> (WorkspaceSnapshot, TreeProjection) {
        let nodes = [
            ResourceNode(id: "first", title: "First", content: .note(body: "Note")),
            ResourceNode(
                id: "reply", title: "ChatGPT plan",
                content: .message(
                    role: .assistant,
                    body: String(
                        repeating: "This is a real response with enough text to wrap naturally. ",
                        count: 20)), status: .complete),
            ResourceNode(id: "last", title: "Last", content: .note(body: "Note")),
        ]
        return (.init(nodes: nodes), TreeProjection(rows: nodes.map { ($0, 0) }))
    }

    @Test func selectedReplyWrapsAndMovesFollowingRowsWithoutOverlappingMetrics() throws {
        let (snapshot, projection) = fixture(), index = WorkspaceIndex(snapshot)
        let viewport = Rect(0, 0, 520, 220)
        let inactive = TreeRowsLayout(
            projection: projection, index: index, selectedID: nil, in: viewport)
        let active = TreeRowsLayout(
            projection: projection, index: index, selectedID: "reply", in: viewport)
        #expect(inactive.row(1).height == WorkspaceStyle.rowHeight)
        #expect(active.lines.count == 4)
        #expect(active.lines.last?.hasSuffix("…") == true)
        #expect(active.row(1).height > inactive.row(1).height)
        #expect(active.row(2).y == active.row(1).y + active.row(1).height)
        #expect(active.offset(2) == inactive.offset(2) + active.extraHeight)
        var state = CanvasState()
        state.sidebar = false
        state.selectedID = "reply"
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        let display = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 520, height: 260,
            frames: ["tree": Rect(0, 0, 520, 240)], projection: projection)
        let reply = try #require(display.hits.first { $0.action == .select && $0.value == "reply" })
        let last = try #require(display.hits.first { $0.action == .select && $0.value == "last" })
        #expect(reply.accessibility.label?.contains("This is a real response") == true)
        #expect(reply.accessibility.label?.contains("ChatGPT plan") == false)
        #expect(last.rect.y >= reply.rect.y + reply.rect.height)
        #expect(
            !display.commands.contains { command in
                if case .text(_, let text, _, _, _) = command { return text == "ChatGPT plan" }
                return false
            })
    }

    @Test func scrollingAndRevealUseExpandedHeightAtNarrowAndWideWidths() {
        let (snapshot, projection) = fixture(), index = WorkspaceIndex(snapshot)
        for width in [320.0, 900] {
            let layout = TreeRowsLayout(
                projection: projection, index: index, selectedID: "reply",
                in: Rect(0, 0, width, 60), scroll: 9999)
            #expect(layout.scroll == layout.contentHeight - 60)
            #expect(layout.visibleRange.contains(2))
            #expect(layout.revealing(2) == layout.scroll)
            let top = TreeRowsLayout(
                projection: projection, index: index, selectedID: "reply", in: Rect(0, 0, width, 60)
            )
            #expect(top.visibleRange.contains(1))
            #expect(top.revealing(2) > 2 * WorkspaceStyle.rowHeight - 60)
        }
    }
}
