import Foundation
import Testing
import StingProtocol
@testable import StingRender

@Suite(.serialized)
struct SVGPresentationTests {
    @Test func switchesBetweenPreviewSourceAndBothOrientations() throws {
        let code =
            "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 10 10\"><circle r=\"4\"/></svg>"
        let markdown = "Before\n\n```svg\n" + code + "\n```\n\nAfter"
        let source = try #require(SVGPreviewSource.encode(code + "\n")),
            id = String(source.hashValue)
        defer { SVGPresentation.shared.select("preview|" + id) }
        for width in [300.0, 900] {
            for mode in SVGPresentation.Mode.allCases {
                #expect(SVGPresentation.shared.select(mode.rawValue + "|" + id))
                var frame = DisplayList(width: width, height: 3000)
                MarkdownRenderer().draw(
                    markdown: markdown, in: Rect(0, 0, width, 3000), namespace: "test", into: &frame
                )
                let controls = frame.hits.filter { $0.action == .svgPresentation }
                #expect(controls.count == 1)
                let control = try #require(controls.first)
                #expect(control.value == mode.next.rawValue + "|" + id)
                #expect(
                    control.accessibility.label == "SVG view: " + mode.title + ". Switch to "
                        + mode.next.title)
                #expect(control.rect.width == 30)
                #expect(
                    frame.commands.contains {
                        if case .rotatedIcon(_, let icon, _, _) = $0 { return icon == mode.icon }
                        return false
                    })
                #expect(control.rect.x + control.rect.width > width - 40)
                #expect(controls.allSatisfy { Rect(0, 0, width, 3000).contains($0.rect) })
                let images = frame.commands.compactMap {
                    if case .imagePreview(let rect, _, _) = $0 { rect } else { nil }
                }
                #expect(images.count == (mode == .code ? 0 : 1))
                let codeDocument = frame.textDocuments.first {
                    $0.text.contains("<svg") && !$0.lines.isEmpty
                }
                if mode == .preview {
                    #expect(frame.hits.allSatisfy { $0.action != .copyText })
                } else {
                    #expect(codeDocument != nil)
                    #expect(
                        frame.hits.contains { $0.action == .copyText && $0.value.contains("<svg") })
                }
                if mode == .sideBySide, let image = images.first,
                    let line = codeDocument?.lines.first
                {
                    #expect(line.rect.x > image.x + image.width)
                }
                if mode == .stacked, let image = images.first, let line = codeDocument?.lines.first
                {
                    #expect(line.rect.y > image.y + image.height)
                }
                #expect(frame.textDocuments.contains { $0.lines.contains { $0.text == "After" } })
            }
        }
    }

    @Test func selectionInvalidatesPreparedNotebookWithoutAnEdit() async throws {
        let code = "<svg viewBox=\"0 0 20 20\"><rect width=\"20\" height=\"20\"/></svg>"
        let root = ResourceNode(id: "svg-chat", title: "Chat", content: .conversation)
        let message = ResourceNode(
            id: "svg-message", parentID: root.id, title: "SVG",
            content: .message(role: .assistant, body: "```svg\n" + code + "\n```"))
        let snapshot = WorkspaceSnapshot(nodes: [root, message]), preparer = NotebookPreparer()
        let source = try #require(SVGPreviewSource.encode(code + "\n")),
            id = String(source.hashValue)
        defer { SVGPresentation.shared.select("preview|" + id) }
        _ = await preparer.prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 600)
        SVGPresentation.shared.select("stacked|" + id)
        _ = await preparer.prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 600)
        #expect(await preparer.preparationCount == 2)
    }

    @Test func restoredConversationDefersParsingUntilPrepared() async {
        let root = ResourceNode(id: "restored", title: "Restored chat", content: .conversation)
        let message = ResourceNode(
            id: "reply", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: "Restored transcript"))
        let snapshot = WorkspaceSnapshot(nodes: [root, message])
        var state = CanvasState()
        state.panes = .leaf(Pane(id: "restored-pane", resourceID: root.id, content: .resource))
        state.defersNotebookPreparation = true
        let frames = state.panes.frames(in: Rect(0, 0, 800, 600))
        let pending = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 800, height: 600, frames: frames)
        #expect(!pending.textDocuments.contains { $0.text.contains("Restored transcript") })
        state.notebooks["restored-pane"] = await NotebookPreparer().prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 800)
        let ready = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 800, height: 600, frames: frames)
        #expect(ready.textDocuments.contains { $0.text.contains("Restored transcript") })
    }
}
