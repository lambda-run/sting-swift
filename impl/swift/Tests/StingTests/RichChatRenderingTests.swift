import Foundation
import Testing
import StingProtocol
import StingRender

struct RichChatRenderingTests {
    @Test func compactTranscriptKeepsPromptsLiteralAndRichOutputSelectable() async throws {
        let root = ResourceNode(id: "compact", title: "Session", content: .conversation)
        let prompt = ResourceNode(
            id: "input", parentID: root.id, title: "You",
            content: .message(role: .user, body: "Explain **this** and `echo` 👩🏽‍💻"))
        let code = "echo 'café'\n"
        let reply = ResourceNode(
            id: "output", parentID: prompt.id, title: "Assistant",
            content: .message(
                role: .assistant,
                body: "**Result**: [details](https://example.com).\n\n```bash\n" + code + "```"),
            status: .complete)
        let snapshot = WorkspaceSnapshot(nodes: [root, prompt, reply])
        for width in [300.0, 900] {
            let notebook = await NotebookPreparer().prepare(
                root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: width)
            var frame = DisplayList(width: width, height: 900)
            notebook.draw(snapshot: snapshot, in: Rect(0, 0, width, 900), scroll: 0, into: &frame)
            let document = try #require(frame.textDocuments.first)
            #expect(document.text.contains("Explain **this** and `echo`"))
            #expect(
                document.lines.flatMap { $0.runs ?? [] }.contains {
                    $0.text == "Result" && $0.style?.bold == true
                })
            #expect(
                frame.hits.contains { $0.action == .openLink && $0.value == "https://example.com" })
            #expect(frame.hits.contains { $0.action == .copyText && $0.value == code })
            let text = document.text as NSString
            for line in document.lines {
                #expect(line.start >= 0 && line.start + line.text.utf16.count <= text.length)
                #expect(
                    text.substring(
                        with: NSRange(location: line.start, length: line.text.utf16.count))
                        == line.text)
            }
        }
    }
    @Test func sameSecondMessagesRetainSendOrderAfterWireRoundTrip() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var user = ResourceNode(
            id: "z-user", parentID: root.id, title: "You",
            content: .message(role: .user, body: "Hello"))
        var reply = ResourceNode(
            id: "a-assistant", parentID: user.id, title: "Assistant",
            content: .message(role: .assistant, body: ""), status: .running)
        var followup = ResourceNode(
            id: "b-followup", parentID: reply.id, title: "You",
            content: .message(role: .user, body: "Next"))
        user.createdAt = Date(timeIntervalSince1970: 1.1)
        reply.createdAt = Date(timeIntervalSince1970: 1.2)
        followup.createdAt = Date(timeIntervalSince1970: 1.3)
        let snapshot = try WireCodec.decoder().decode(
            WorkspaceSnapshot.self,
            from: WireCodec.encoder().encode(
                WorkspaceSnapshot(nodes: [root, user, reply, followup])))
        #expect(
            Notebook(root: root, snapshot: snapshot).cells.map(\.node.id) == [
                user.id, reply.id, followup.id,
            ])
    }
    @Test(arguments: [390.0, 900.0, 1800.0])
    func nestedRepliesAndPromptsKeepTheSameTextGuide(width: Double) async throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var user = ResourceNode(
            id: "question", parentID: root.id, title: "You",
            content: .message(role: .user, body: "Hello"))
        user.createdAt = Date(timeIntervalSince1970: 1)
        var reply = ResourceNode(
            id: "answer", parentID: user.id, title: "Assistant",
            content: .message(role: .assistant, body: "Reply"), status: .complete)
        reply.createdAt = Date(timeIntervalSince1970: 2)
        let snapshot = WorkspaceSnapshot(nodes: [root, user, reply])
        let raw = Notebook(root: root, snapshot: snapshot)
        let cached = await NotebookPreparer().prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: width)
        #expect(raw.height(width: width) == cached.height(width: width))
        for notebook in [raw, cached] {
            var frame = DisplayList(width: width, height: 700)
            notebook.draw(snapshot: snapshot, in: Rect(0, 0, width, 700), scroll: 0, into: &frame)
            let document = try #require(frame.textDocuments.first)
            let outgoing = try #require(document.lines.first { $0.text == "› Hello" })
            let incoming = try #require(document.lines.first { $0.text == "Reply" })
            #expect(outgoing.rect.x == incoming.rect.x)
            #expect(incoming.rect.x < 30)
            #expect(document.text.contains("› Hello") && document.text.contains("Reply"))
            #expect(
                document.lines.allSatisfy { $0.rect.x >= 0 && $0.rect.x + $0.rect.width <= width })
        }
    }
    private func render(_ text: String, width: Double = 500, scroll: Double = 0) -> DisplayList {
        var frame = DisplayList(width: width, height: 700)
        MarkdownRenderer().draw(
            markdown: text, in: Rect(0, 0, width, 700), scroll: scroll, into: &frame)
        return frame
    }
    @Test func inlineFormattingProducesStyledSelectableTextAndSafeLinks() throws {
        let frame = render("**Bold** and *italic*, `code` and [link](https://example.com).")
        let doc = try #require(frame.textDocuments.first)
        #expect(doc.text == "Bold and italic, code and link.\n")
        let runs = doc.lines.flatMap { $0.runs ?? [] }
        #expect(runs.contains { $0.text == "Bold" && $0.style?.bold == true })
        #expect(runs.contains { $0.text == "italic" && $0.style?.italic == true })
        #expect(runs.contains { $0.text == "code" && $0.style?.code == true })
        #expect(frame.hits.contains { $0.action == .openLink && $0.value == "https://example.com" })
        let unsafe = render("[bad](javascript:alert) [data](data:text/html,test)")
        #expect(!unsafe.hits.contains { $0.action == .openLink })
        #expect(MediaContent.safeLink("file:///etc/passwd") == nil)
    }
    @Test func styledWrappingPreservesUnicodeAndStaysInsideNarrowViewport() throws {
        let frame = render("**WWWWWWWWWWWWWWWW** *👩🏽‍💻 café é* `narrow_code`", width: 180)
        let doc = try #require(frame.textDocuments.first)
        #expect(doc.lines.map(\.text).joined() == "WWWWWWWWWWWWWWWW 👩🏽‍💻 café é narrow_code")
        for line in doc.lines { #expect(line.rect.x >= 0 && line.rect.x + line.rect.width <= 180) }
    }
    @Test func nestedListsTasksAndQuotesHaveStructure() throws {
        let doc = try #require(
            render("- Parent\n  - Nested\n- [x] Done\n> Quoted").textDocuments.first)
        #expect(doc.text.contains("• Parent\n• Nested\n☑ Done\nQuoted"))
        #expect(doc.lines[1].rect.x > doc.lines[0].rect.x)
        #expect(doc.lines.last!.rect.x > doc.lines[0].rect.x)
    }
    @Test func tableCellsWrapAndCopyAsRowsAndColumns() throws {
        let frame = render(
            "| Name | Value |\n| --- | --- |\n| **A** | `x|y` |\n| Long long long long name | hello |",
            width: 260)
        let doc = try #require(frame.textDocuments.first)
        #expect(doc.text == "Name\tValue\nA\tx|y\nLong long long long name\thello\n")
        #expect(doc.lines.contains { $0.text == "Value" && $0.rect.x > 100 })
        #expect(
            doc.lines.filter {
                $0.start >= doc.text.range(of: "Long")!.lowerBound.utf16Offset(in: doc.text)
            }.count > 2)
        #expect(!doc.text.contains("---"))
    }
    @Test func codeHasLanguageSyntaxAndExactCopyAction() throws {
        let code = "def f():\n\treturn \"🐝\"\n"
        let frame = render("```python\n" + code + "```")
        #expect(frame.hits.contains { $0.action == .copyText && $0.value == code })
        #expect(
            frame.commands.contains {
                if case .text(_, "python", _, _, _) = $0 { true } else { false }
            })
        #expect(
            frame.textDocuments.first?.lines.flatMap { $0.runs ?? [] }.contains {
                $0.ink == .accent
            } == true)
        let clipped = render("```python\n" + code + "```", scroll: 45)
        #expect(clipped.hits.allSatisfy { $0.rect.y >= 0 && $0.rect.height > 0 })
    }
    @Test func attachmentsRemainVisibleForBothRolesAndReferencesAreDeduplicated() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var reply = ResourceNode(
            id: "answer", parentID: root.id, title: "Reply",
            content: .message(role: .assistant, body: "Files attached"))
        let image = ResourceNode(
            id: "image", title: "image.png", content: .artifact(path: "/tmp/image.png"))
        let video = ResourceNode(
            id: "video", title: "clip.mp4", content: .artifact(path: "/tmp/clip.mp4"))
        let file = ResourceNode(
            id: "file", title: "notes.pdf", content: .artifact(path: "/tmp/notes.pdf"))
        reply.contextIDs = [image.id, video.id, image.id, file.id]
        let snapshot = WorkspaceSnapshot(nodes: [root, reply, image, video, file])
        let notebook = Notebook(root: root, snapshot: snapshot)
        #expect(notebook.cells.count == 4)
        var frame = DisplayList(width: 500, height: 900)
        notebook.draw(snapshot: snapshot, in: Rect(0, 0, 500, 900), scroll: 0, into: &frame)
        #expect(frame.textDocuments.first?.text.contains("image.png") == true)
        #expect(frame.textDocuments.first?.text.contains("clip.mp4") == true)
    }
    @Test func inlineMediaUsesTypedCardsAndRejectsUnsupportedSchemes() throws {
        #expect(MediaContent(source: "javascript:alert(1)") == nil)
        #expect(MediaContent(source: "data:image/png;base64,abc") == nil)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = directory.appendingPathComponent("image.png"),
            video = directory.appendingPathComponent("clip.mp4")
        try Data().write(to: image)
        try Data().write(to: video)
        let frame = render(
            "![Demo](<\(image.path)>)\n<video src=\"\(video.path)\" controls></video>")
        #expect(
            frame.commands.contains {
                if case .imagePreview(_, let path, _) = $0 { path == image.path } else { false }
            })
        #expect(frame.inlineMedia?.first?.source == video.path)
        #expect(frame.hits.contains { $0.action == .playVideo })
        #expect(frame.textDocuments.first?.text.contains("<video") == false)
        let missing = render("![Missing](/does/not/exist.png)")
        #expect(!missing.hits.contains { $0.action == .openMedia })
        #expect(
            missing.commands.contains {
                if case .imagePreview(_, "/does/not/exist.png", false) = $0 { true } else { false }
            })  // The shared native state owns failure and retry.
    }
    @Test func attachmentChangesInvalidatePreparedNotebook() async throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let message = ResourceNode(
            id: "m", parentID: root.id, title: "M",
            content: .message(role: .user, body: "See attached"))
        var snapshot = WorkspaceSnapshot(nodes: [root, message])
        let preparer = NotebookPreparer()
        _ = await preparer.prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 500)
        snapshot.nodes.append(
            ResourceNode(
                id: "child", parentID: message.id, title: "Image",
                content: .artifact(path: "/tmp/demo.png")))
        let next = await preparer.prepare(
            root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 500)
        #expect(next.cells.count == 2)
        #expect(await preparer.preparationCount == 2)
    }
}
