import Foundation
import Testing
import StingProtocol
import StingRender
import StingRuntime

struct TextPreviewLimitTests {
    private func isBinary(_ content: NodeContent) -> Bool {
        if case .artifact = content { true } else { false }
    }
    @Test(arguments: [TextEncoding.utf8, .utf8BOM, .utf16LE, .utf16BE])
    func partialCodeUnitsStayTextAndFullDocumentSavesClearThePreviewMarker(encoding: TextEncoding)
        async throws
    {
        let count = encoding == .utf8 ? 65_535 : (encoding == .utf8BOM ? 65_532 : 32_766)
        let prefix = String(repeating: "a", count: count), original = prefix + "🐝 trailing text"
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: path) }
        try encoding.encode(original).write(to: path)
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "Preview", content: .artifact(path: path.path))))
        try await engine.discover(id)
        let preview = try #require(await engine.snapshot().node(id))
        guard case .textFile = preview.content else {
            Issue.record("A preview boundary must not turn valid Unicode into a binary artifact")
            return
        }
        #expect(preview.binaryPreviewConfirmed == nil)
        #expect(preview.content.text == prefix + "🐝" && preview.textPreviewTruncated == true)
        #expect(!preview.content.text.contains("�"))
        let restored = try WireCodec.decoder().decode(
            ResourceNode.self, from: WireCodec.encoder().encode(preview))
        #expect(restored.textPreviewTruncated == true)
        let document = try #require(await engine.openDocument(id))
        #expect(document.originalText == original && document.encoding == encoding)
        _ = try await engine.saveDocument(document, text: original)
        let saved = try #require(await engine.snapshot().node(id))
        #expect(saved.content.text == original && saved.textPreviewTruncated != true)
        await engine.shutdown()
    }
    @Test func exactLimitIsCompleteAndReloadingShorterOrBinaryFilesClearsTheMarker() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: path) }
        let engine = try WorkspaceEngine(), exact = String(repeating: "a", count: 65_536)
        try Data(exact.utf8).write(to: path)
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "Preview", content: .artifact(path: path.path))))
        try await engine.discover(id)
        #expect(await engine.snapshot().node(id)?.content.text == exact)
        #expect(await engine.snapshot().node(id)?.textPreviewTruncated != true)
        try Data((exact + "more").utf8).write(to: path)
        try await engine.discover(id)
        #expect(await engine.snapshot().node(id)?.textPreviewTruncated == true)
        try Data("Shorter".utf8).write(to: path)
        try await engine.discover(id)
        #expect(await engine.snapshot().node(id)?.textPreviewTruncated != true)
        try Data((exact + "more").utf8).write(to: path)
        try await engine.discover(id)
        try (Data(String(repeating: "a", count: 65_535).utf8) + Data([0, 255, 1, 2, 3])).write(
            to: path)
        try await engine.discover(id)
        let boundary = try #require(await engine.snapshot().node(id))
        #expect(isBinary(boundary.content))
        try Data([0, 1, 2, 255]).write(to: path)
        try await engine.discover(id)
        let binary = try #require(await engine.snapshot().node(id))
        #expect(isBinary(binary.content))
        #expect(binary.binaryPreviewConfirmed == true)
        #expect(await engine.snapshot().node(id)?.textPreviewTruncated != true)
        await engine.shutdown()
    }

    @Test func workspaceRendersCompleteMarkdownFromTheOpenDocument() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: path) }
        let finalLine = "Text past the preview cutoff. 🐝"
        let tail = "## Final section\n\n" + finalLine + "\n"
        let original = String(repeating: "A paragraph for the preview.\n\n", count: 2500) + tail
        try Data(original.utf8).write(to: path)
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "Reference", content: .artifact(path: path.path))))
        try await engine.discover(id)
        let snapshot = await engine.snapshot()
        let preview = try #require(snapshot.node(id))
        let document = try #require(await engine.openDocument(id))
        await engine.shutdown()
        #expect(preview.textPreviewTruncated == true)
        #expect(!preview.content.text.contains(tail))

        var state = CanvasState()
        state.panes = .leaf(Pane(id: "reader", resourceID: id))
        state.defersDocumentPreparation = true
        state.fullPreviewText[id] = document.originalText
        let frame = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 900, height: 500, frames: [:])
        let request = try #require(frame.documentPreparations?.first)
        #expect(request.source == original)
        let prepared = try #require(
            await DocumentPreparer().prepare(source: request.source, width: request.width))
        state.preparedDocuments[request.id] = prepared
        state.paneScroll["reader"] = prepared.height
        let lastPage = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 900, height: 500, frames: [:])
        #expect(lastPage.textDocuments.contains { $0.lines.contains { $0.text == finalLine } })
        #expect(!lastPage.hits.contains { $0.value.contains("Partial file preview") })
    }
}
