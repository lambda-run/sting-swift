import Foundation
import Testing
import StingProtocol
@testable import StingRender

@Suite(.serialized)
struct RenderAuditFixTests {
    @Test func oversizedMermaidLinkStyleReturnsAnError() {
        let source =
            "flowchart TD\nA-->B\nlinkStyle " + String(repeating: "9", count: 100) + " stroke:red"
        #expect(MermaidDiagram(source).error != nil)
        #expect(MermaidDiagram("flowchart TD\nA-->B\nlinkStyle 0 stroke:red").error == nil)
    }

    @Test func hexScrollBoundsAndSlicedDataKeepLogicalOffsets() throws {
        let rect = Rect(0, 0, 400, 200)
        for scroll in [1e100, Double.greatestFiniteMagnitude, .nan, .infinity, -1] {
            var list = DisplayList(width: 400, height: 200)
            HexRenderer().draw(Data([0xAB]), totalBytes: 1, in: rect, scroll: scroll, into: &list)
            _ = try JSONEncoder().encode(list)
            if scroll.isFinite && scroll > 200 { #expect(list.hits.isEmpty) }
        }
        var list = DisplayList(width: 400, height: 200)
        let slice = Data([0xFF, 0xAB, 0xCD]).dropFirst()
        HexRenderer().draw(slice, totalBytes: 2, in: rect, scroll: 0, into: &list)
        #expect(list.hits.map(\.accessibility.label) == ["Byte 00000000, AB", "Byte 00000001, CD"])
    }

    @Test func negativeFractionFormattingPreservesSignAndRounding() {
        #expect(MetricFormatting.decimal(-0.5) == "-0.5")
        #expect(MetricFormatting.decimal(-0.04) == "-0.0")
        #expect(MetricFormatting.decimal(-1234.5) == "-1,234.5")
        #expect(MetricFormatting.decimal(0.5) == "0.5")
    }

    @Test func mermaidPresentationInvalidatesPreparedNotebook() async throws {
        let code = "flowchart TD\nA-->B\n"
        let root = ResourceNode(id: "root", title: "Chat", content: .conversation)
        let message = ResourceNode(
            id: "message", parentID: root.id, title: "Diagram",
            content: .message(role: .assistant, body: "```mermaid\n" + code + "```"))
        let snapshot = WorkspaceSnapshot(nodes: [root, message]), index = WorkspaceIndex(snapshot)
        let preparer = NotebookPreparer()
        let source = try #require(MermaidPreviewSource.encode(code))
        let id = String(source.hashValue)
        defer { SVGPresentation.shared.select("preview|" + id) }
        _ = await preparer.prepare(root: root, snapshot: snapshot, index: index, width: 600)
        SVGPresentation.shared.select("code|" + id)
        _ = await preparer.prepare(root: root, snapshot: snapshot, index: index, width: 600)
        #expect(await preparer.preparationCount == 2)
    }

    @Test func diagramChoicesDoNotInvalidatePlainTranscriptLayouts() async {
        let root = ResourceNode(id: "plain-root", title: "Chat", content: .conversation)
        let message = ResourceNode(
            id: "plain-message", parentID: root.id, title: "Text",
            content: .message(role: .assistant, body: "Ordinary text"))
        let snapshot = WorkspaceSnapshot(nodes: [root, message]), index = WorkspaceIndex(snapshot)
        let preparer = NotebookPreparer()
        _ = await preparer.prepare(root: root, snapshot: snapshot, index: index, width: 600)
        SVGPresentation.shared.select("code|plain-transcript-test")
        _ = await preparer.prepare(root: root, snapshot: snapshot, index: index, width: 600)
        #expect(await preparer.preparationCount == 1)
    }

    @Test func taskBatchProjectionMatchesIndividualTaskProjection() throws {
        var a = ResourceNode(id: "a", parentID: "workspace", title: "A", content: .note(body: ""))
        a.task = AgentTask(objective: "A", agents: ["agent-a": .builder])
        var b = ResourceNode(id: "b", parentID: "workspace", title: "B", content: .note(body: ""))
        b.task = AgentTask(objective: "B", agents: ["agent-b": .reviewer])
        let snapshot = WorkspaceSnapshot(nodes: [
            ResourceNode(id: "workspace", title: "Workspace", content: .workspace), a, b,
            ResourceNode(
                id: "agent-a", parentID: "a", title: "Builder", content: .agent(provider: "test")),
            ResourceNode(
                id: "agent-b", parentID: "b", title: "Reviewer", content: .agent(provider: "test")),
        ])
        let index = WorkspaceIndex(snapshot),
            batch = AgentTubeGraph.projectTasks(snapshot, index: index)
        #expect(batch["a"]?.stations.map(\.endpoint.resourceID) == ["agent-a"])
        #expect(batch["b"]?.stations.map(\.endpoint.resourceID) == ["agent-b"])
        for id in ["a", "b"] {
            let expected = AgentTubeGraph.project(snapshot, index: index, taskID: id)["workspace"]
            #expect(batch[id]?.stations.map(\.id) == expected?.stations.map(\.id))
            #expect(batch[id]?.messages.map(\.id) == expected?.messages.map(\.id))
            #expect(batch[id]?.totalCount == expected?.totalCount)
            #expect(batch[id]?.taskID == id)
        }
    }

    @Test func mediaAvailabilityIsAnExplicitPreparedInput() {
        #expect(MediaContent(source: "/does-not-exist/a.pdf")?.available == true)
        #expect(MediaContent(source: "/does-not-exist/a.pdf", available: false)?.available == false)
        #expect(MediaContent(source: "javascript:alert(1)") == nil)
    }

    @Test func mobileTranscriptScalingChangesTextGeometryAndPreservesLinks() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let reply = ResourceNode(
            id: "reply", parentID: root.id, title: "Reply",
            content: .message(
                role: .assistant,
                body:
                    "A [link](https://example.com) and enough text to wrap across a narrow mobile conversation."
            ))
        let snapshot = WorkspaceSnapshot(nodes: [root, reply])
        var state = MobileWorkspaceState()
        state.selectedID = root.id
        let layout = MobileWorkspaceLayout()
        let normal = layout.draw(
            snapshot: snapshot, state: state, width: 390, height: 1000, textScale: 1
        ).displayList
        let large = layout.draw(
            snapshot: snapshot, state: state, width: 390, height: 1000, textScale: 1.5
        ).displayList
        let normalText = try #require(normal.textDocuments.first)
        let largeText = try #require(large.textDocuments.first)
        #expect(largeText.lines.first!.size == normalText.lines.first!.size * 1.5)
        #expect(largeText.lines.count > normalText.lines.count)
        #expect(large.hits.contains { $0.action == .openLink && $0.value == "https://example.com" })
        _ = try JSONEncoder().encode(large)
    }
}
