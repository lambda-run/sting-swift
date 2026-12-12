import Foundation
import Testing
import StingProtocol
import StingRender

struct ChatPresentationTests {
    @Test func conversationAndComposerShareResponsiveInsetsAndKeepWordsIntact() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let body = Array(repeating: "Can we review the workspace layout together?", count: 8).joined(separator: " ")
        let prompt = ResourceNode(id: "prompt", parentID: root.id, title: "You", content: .message(role: .user, body: body))
        let snapshot = WorkspaceSnapshot(nodes: [root, prompt])
        for (width, inset) in [(280.0, 8.0), (600, 16), (1200, 24)] {
            let composer = ComposerContentLayout(width: width, height: 184, docked: true,
                attachmentWidths: [], suggestionCount: 0, hasStatus: false)
            var list = DisplayList(width: width, height: 800)
            Notebook(root: root, snapshot: snapshot).draw(snapshot: snapshot,
                in: Rect(0, 0, width, 800), scroll: 0, into: &list)
            let lines = try #require(list.textDocuments.first).lines
            #expect(composer.editor.x == inset)
            #expect(lines.first?.rect.x == inset + 16)
            #expect(lines.count > 1)
            #expect(lines.map(\.text).joined() == "› " + body)
            for (line, next) in zip(lines, lines.dropFirst()) {
                #expect(line.text.last?.isWhitespace == true || next.text.first?.isWhitespace == true)
            }
        }
    }

    @Test func promptsAndOutputShareACompactLeftAlignedStream() throws {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        var user = ResourceNode(
            id: "user", parentID: root.id, title: "You",
            content: .message(role: .user, body: "Looks good!"))
        user.createdAt = Date(timeIntervalSince1970: 1)
        var assistant = ResourceNode(
            id: "assistant", parentID: root.id, title: "Assistant",
            content: .message(role: .assistant, body: "Here is the next step."))
        assistant.createdAt = Date(timeIntervalSince1970: 2)
        let snapshot = WorkspaceSnapshot(nodes: [root, user, assistant])
        for width in [300.0, 600, 1200] {
            var frame = DisplayList(width: width, height: 600)
            Notebook(root: root, snapshot: snapshot).draw(
                snapshot: snapshot, in: Rect(0, 0, width, 600), scroll: 0, into: &frame)
            let doc = try #require(frame.textDocuments.first)
            let outgoing = try #require(doc.lines.first { $0.text == "› Looks good!" })
            let incoming = try #require(doc.lines.first { $0.text == "Here is the next step." })
            #expect(outgoing.rect.x == incoming.rect.x)
            #expect(outgoing.mono)
            #expect(outgoing.rect.x + outgoing.rect.width <= width)
            #expect(doc.text.hasPrefix("› Looks good!"))
            #expect(!doc.text.contains("Assistant\n"))
            #expect(
                !frame.commands.contains {
                    if case .rounded(_, 16, let ink) = $0 { ink == .selected } else { false }
                })
            #expect(Notebook(root: root, snapshot: snapshot).height(width: width) < 70)
        }
    }
    @Test func preparedAndImmediateTranscriptLayoutsAgree() async {
        let root = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let user = ResourceNode(
            id: "user", parentID: root.id, title: "You",
            content: .message(
                role: .user, body: String(repeating: "A longer outgoing message. ", count: 20)))
        let snapshot = WorkspaceSnapshot(nodes: [root, user]), preparer = NotebookPreparer()
        for width in [280.0, 800, 1600] {
            let prepared = await preparer.prepare(
                root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: width)
            let immediate = Notebook(root: root, snapshot: snapshot)
            #expect(prepared.height(width: width) == immediate.height(width: width))
            var a = DisplayList(width: width, height: 2000), b = a
            prepared.draw(snapshot: snapshot, in: Rect(0, 0, width, 2000), scroll: 0, into: &a)
            immediate.draw(snapshot: snapshot, in: Rect(0, 0, width, 2000), scroll: 0, into: &b)
            #expect(a.textDocuments.first?.text == b.textDocuments.first?.text)
            #expect(
                a.textDocuments.first?.lines.map(\.rect) == b.textDocuments.first?.lines.map(\.rect)
            )
        }
    }
    @Test func waveformHasRealAmplitudeVariationOneSeekTargetAndPlayedTint() {
        var frame = DisplayList(width: 400, height: 100)
        AudioWaveform.draw(
            samples: [0.05, 0.2, 1, 0.45, 0.1], progress: 0.5, in: Rect(10, 10, 300, 30),
            source: "/tmp/a.wav", into: &frame)
        let bars = frame.commands.compactMap {
            if case .rounded(let rect, _, let ink) = $0 { return (rect, ink) }
            return nil
        }
        #expect(Set(bars.map { $0.0.height }).count > 2)
        #expect(bars.contains { $0.1.a == 1 } && bars.contains { $0.1.a < 1 })
        #expect(frame.hits.count == 1 && frame.hits[0].action == .seekAudio)
        #expect(frame.hits[0].value == "0.5\n/tmp/a.wav")
    }
    @Test func videoAndAudioCardsReservePreviewSurfaces() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (name, kind) in [("a.mp4", MediaPreviewKind.video), ("a.wav", .audio)] {
            let file = directory.appendingPathComponent(name)
            try Data().write(to: file)
            let content = try #require(MediaContent(source: file.path))
            var frame = DisplayList(width: 400, height: 400)
            content.draw(
                in: Rect(0, 0, 400, content.height(width: 400)), viewport: Rect(0, 0, 400, 400),
                into: &frame)
            #expect(
                frame.commands.contains {
                    if case .mediaPreview(_, let source, let type) = $0 {
                        source == file.path && type == kind
                    } else {
                        false
                    }
                })
        }
    }
}
