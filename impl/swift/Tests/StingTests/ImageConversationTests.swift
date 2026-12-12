import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

struct ImageConversationTests {
    private let pixel = Data(
        base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII="
    )!

    @Test func imageReadReturnsPixelsAndRendersBesideAssistantReply() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString + ".png")
        try pixel.write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let id = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "sample.png", content: .artifact(path: path.path))))
        let registry = try await engine.actionRegistry()
        let call = ActionCall(
            id: "read-image", name: BuiltinAction.resourceRead.rawValue,
            arguments: ["resourceID": .string(id)])
        let result = await registry.invoke(
            call, context: .init(workspaceID: workspace, origin: .model))
        #expect(!result.isError)
        let image = try #require(ModelImage(result: result))
        #expect(image.path == path.path && !image.data.isEmpty)
        #expect(image.data.count <= 524_288)

        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let reply = ResourceNode(
            id: "reply", parentID: root.id, title: "Assistant",
            content: .message(role: .assistant, body: "Here is the image."))
        var action = ResourceNode(
            id: "action", parentID: reply.id, title: "Read image",
            content: .message(role: .tool, body: ""))
        action.actionCall = call
        action.actionResult = result
        let resource = try #require(await engine.snapshot().node(id))
        let snapshot = WorkspaceSnapshot(nodes: [root, reply, action, resource])
        let presentation = ActionPresentation(node: action, snapshot: snapshot)
        #expect(presentation.text.isEmpty && !presentation.code)
        let notebook = Notebook(root: root, snapshot: snapshot)
        #expect(notebook.cells.filter { if case .media = $0 { true } else { false } }.count == 1)
        for width in [320.0, 900.0] {
            var display = DisplayList(width: width, height: 1200)
            notebook.draw(
                snapshot: snapshot, in: Rect(0, 0, width, 1200), scroll: 0,
                owner: PaneControlTarget("pane", root.id), into: &display)
            #expect(display.messageContextRegions?.contains {
                $0.target == PaneControlTarget("pane", resource.id).encoded
            } == true)
            #expect(
                display.commands.contains {
                    if case .imagePreview(_, let source, _) = $0 {
                        source == path.path
                    } else {
                        false
                    }
                })
            #expect(!display.hits.contains { $0.action == .openMedia && $0.value == path.path })  // The native decoder exposes opening only after pixels are ready.
        }
        await engine.shutdown()
    }

    @Test func providerRequestsCarryImageBlocksWithoutBase64InToolText() throws {
        let image = ModelImage(mediaType: "image/png", data: pixel, path: "/sample.png")
        let call = ActionCall(
            id: "image-call", name: "resource_read", arguments: ["resourceID": .string("image")])
        let result = ActionResult(
            callID: call.id,
            content: .object(["content": .string("Image contents attached"), "image": image.value]))
        let history = [
            ModelTurn(role: .user, content: "What is in the image?"),
            ModelTurn(role: .assistant, toolCalls: [call]),
            ModelTurn(role: .tool, toolResults: [result]),
        ]
        for style in [ProviderFormat.responses, .openAI, .anthropic] {
            let body = try #require(
                JSONSerialization.jsonObject(
                    with: ModelRequestBody.encode(history, model: "vision-fixture", style: style))
                    as? [String: Any])
            let messages = try #require(
                body[style == .responses ? "input" : "messages"] as? [[String: Any]])
            if style == .anthropic {
                let blocks = try #require(messages.last?["content"] as? [[String: Any]])
                let tool = try #require(blocks.first)
                let content = try #require(tool["content"] as? [[String: Any]])
                #expect(content.first?["type"] as? String == "text")
                let text = try #require(content.first?["text"] as? String)
                #expect(!text.contains(pixel.base64EncodedString()))
                let source = try #require(content.last?["source"] as? [String: Any])
                #expect(source["data"] as? String == pixel.base64EncodedString())
            } else {
                let content = try #require(messages.last?["content"] as? [[String: Any]])
                #expect(
                    content.last?["type"] as? String
                        == (style == .responses ? "input_image" : "image_url"))
                let url =
                    style == .responses
                    ? content.last?["image_url"] as? String
                    : (content.last?["image_url"] as? [String: Any])?["url"] as? String
                #expect(url == image.dataURL)
                let tool = messages[messages.count - 2]
                let text = try #require(tool[style == .responses ? "output" : "content"] as? String)
                #expect(!text.contains(pixel.base64EncodedString()))
            }
        }
    }
}
