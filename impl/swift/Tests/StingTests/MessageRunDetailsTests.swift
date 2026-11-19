import Foundation
import Testing
import StingProtocol
import StingRender

struct MessageRunDetailsTests {
    private func reply() -> ResourceNode {
        var node = ResourceNode(id: "reply", parentID: "chat", title: "Assistant",
            content: .message(role: .assistant, body: "A reply"), status: .complete)
        node.modelProviderID = "routing-connection"
        node.connectionUsage = [
            .init(requestID: "one", accountID: "account", inputTokens: 100_000,
                outputTokens: 100, seconds: 2, modelID: "model-used-for-this-message")
        ]
        return node
    }
    @Test func messageDetailsUseRecordedModelAndOutputOnlySpeed() throws {
        let node = reply()
        let restored = try WireCodec.decoder().decode(ResourceNode.self, from: WireCodec.encoder().encode(node))
        let summary = MessageRunSummary(restored)
        #expect(summary.model == "model-used-for-this-message")
        #expect(summary.outputRate == 50)
        #expect(summary.text.contains("Output speed: 50.0 tok/s"))
        #expect(summary.text.contains("Input tokens: 100,000"))
        #expect(summary.text.contains("Connection: routing-connection"))
    }
    @Test func duplicateRequestReportsAreReplacedAndDistinctCallsAreCombined() {
        var node = reply()
        node.connectionUsage?.append(.init(requestID: "one", accountID: "account",
            inputTokens: 100_000, outputTokens: 200, seconds: 4, modelID: "model-used-for-this-message"))
        node.connectionUsage?.append(.init(requestID: "two", accountID: "other",
            inputTokens: 20, outputTokens: 100, seconds: 2, modelID: "second-model"))
        let summary = MessageRunSummary(node)
        #expect(summary.requests == 2 && summary.outputRate == 50)
        #expect(summary.model == "model-used-for-this-message, second-model")
    }
    @Test func missingHistoricalMeasurementsAreNotInferredFromTheCurrentModel() {
        var node = reply()
        node.connectionUsage = nil
        node.metrics.tokens = 123
        let summary = MessageRunSummary(node)
        #expect(summary.model == "Not recorded" && summary.outputRate == nil)
        #expect(summary.text.contains("Total tokens: 123"))
        #expect(summary.text.contains("Output speed: Not recorded"))
    }
    @Test func rightClickMenuOwnsMessageActionsAndUsesCurrentPinState() {
        var node = reply()
        let items = MessageContextMenu.items(for: node)
        #expect(items.map(\.action) == [.copy, .info, .followUp, .branch, .open, .pin, .edit, .delete])
        #expect(items.first { $0.action == .pin }?.title == "Pin output")
        node.chatPin = ChatPin(.user)
        #expect(MessageContextMenu.items(for: node).first { $0.action == .pin }?.title == "Unpin output")
        let user = ResourceNode(title: "You", content: .message(role: .user, body: "Hello"))
        #expect(!MessageContextMenu.items(for: user).contains { $0.action == .info })
    }
    @Test(arguments: [240.0, 500, 1000])
    func detailsPanelFitsAndExposesCopyAndClose(width: Double) throws {
        var list = DisplayList(width: width, height: 320)
        let viewport = Rect(0, 0, width, 320)
        MessageRunDetails.draw(reply(), target: PaneControlTarget("pane", "reply").encoded,
            anchor: Rect(width - 38, 280, 26, 24), viewport: viewport, scroll: 0, into: &list)
        let panel = try #require(list.hits.first { $0.action == .messageRunSurface })
        #expect(viewport.contains(panel.rect))
        #expect(list.hits.contains { $0.action == .copyText && $0.value.contains("50.0 tok/s") })
        #expect(list.hits.contains { $0.action == .messageRunClose })
        #expect(MessageRunDetails.scrollOffset(10_000, summary: MessageRunSummary(reply()), panel: panel.rect) > 0)
    }
    @Test func notebookContextMenuAndWorkspaceDetailsUseTheSameMessage() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let snapshot = WorkspaceSnapshot(nodes: [root, reply()])
        let target = PaneControlTarget("pane", "reply").encoded
        var state = CanvasState()
        state.sidebar = false
        state.panes = .leaf(Pane(id: "pane", resourceID: root.id))
        state.notebooks["pane"] = Notebook(root: root, snapshot: snapshot)
        state.messageRunTarget = target
        state.messageRunAnchor = Rect(600, 160, 1, 1)
        let list = WorkspaceLayout().draw(snapshot: snapshot, state: state,
            width: 1000, height: 700, frames: [:])
        #expect(list.messageContextRegions?.contains { $0.target == target } == true)
        #expect(!list.hits.contains { [.messageRunInfo, .chatPinToggle, .chatOutputOpen].contains($0.action) })
        #expect(list.hits.contains { $0.action == .messageRunSurface && $0.value == target })
        #expect(list.hits.contains { $0.action == .copyText && $0.value.contains("model-used-for-this-message") })
    }
}
