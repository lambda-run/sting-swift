import AVFoundation
import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingRender
import StingSpeech

struct MeetingConversationTests {
    @Test func aiContextIncludesAllSpeakersAndExcludesAssistantReplies() async throws {
        let (directory, history, url) = try await fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let entry = try await history.readEntry(url)
        let (root, turns) = MeetingConversation.project(entry: entry, historyURL: url, clips: [], parentID: nil)
        let reply = ResourceNode(id: "reply", parentID: root.id, title: "AI",
            content: .message(role: .assistant, body: "AI answer"))
        let snapshot = WorkspaceSnapshot(nodes: [root, reply] + turns)
        let context = try #require(MeetingAIContext.transcript(for: root.id, in: snapshot))
        #expect(context.contains("Lyndon") && context.contains("Hello."))
        #expect(context.contains("Melina?") && context.contains("Hi."))
        #expect(context.contains("00:00.0–00:00.8"))
        #expect(!context.contains("AI answer"))
        #expect(MeetingAIContext.transcript(for: reply.id, in: snapshot) == nil)
    }
    private func fixture() async throws -> (URL, DictationHistory, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let history = DictationHistory(directory: directory)
        let url = try await history.save(text: "Hello. Hi.", duration: 2, isMeeting: true)
        var report = SpeakerDiarization(status: .complete, segments: [
            .init(speaker: 0, start: 0, end: 0.8, text: "Hello."),
            .init(speaker: 1, start: 0.7, end: 2, text: "Hi."),
        ])
        report.identities = [.init(speaker: 0, confirmedName: "Lyndon"),
                             .init(speaker: 1, suggestedName: "Melina", confidence: .medium)]
        try await history.setDiarization(report, for: url)
        return (directory, history, url)
    }
    @Test func speakerTurnsUseExistingNotebookTextAndAudioCells() async throws {
        let (directory, history, url) = try await fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let entry = try await history.readEntry(url)
        let clips = [MeetingAudioClip(index: 0, url: directory.appendingPathComponent("first.caf")),
                     MeetingAudioClip(index: 1, url: directory.appendingPathComponent("second.caf"))]
        let (root, children) = MeetingConversation.project(entry: entry, historyURL: url, clips: clips, parentID: nil)
        let snapshot = WorkspaceSnapshot(nodes: [root] + children)
        let notebook = Notebook(root: root, snapshot: snapshot)
        let messages = children.filter { $0.participant != nil }
        #expect(messages.count == 2)
        #expect(messages[0].participant?.label == "Lyndon · 00:00.0–00:00.8")
        #expect(messages[1].participant?.label == "Melina? · 00:00.7–00:02.0")
        #expect(notebook.cells.filter { if case .audio = $0 { true } else { false } }.count == 2)
        var list = DisplayList(width: 700, height: 1000)
        notebook.draw(snapshot: snapshot, in: Rect(0, 0, 700, 1000), scroll: 0, into: &list)
        #expect(list.textDocuments.contains { $0.text.contains("Lyndon") && $0.text.contains("Hello.") })
        #expect(list.hits.filter { $0.action == .audioPlayback }.count == 2)
        #expect(list.hits.filter { $0.action == .meetingRenameSpeaker }.count == 2)
        #expect(list.inlineMedia?.count == 2)
        #expect((list.inlineMedia ?? []).allSatisfy { $0.kind == .audio })
        for width in [280.0, 700.0] {
            let prepared = await NotebookPreparer().prepare(root: root, snapshot: snapshot,
                index: WorkspaceIndex(snapshot), width: width)
            #expect(prepared.height(width: width) == notebook.height(width: width))
        }
    }
    @Test func meetingSyncPreservesRepliesPinsAndStableTurnIDs() async throws {
        let (directory, history, url) = try await fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try WorkspaceEngine()
        let entry = try await history.readEntry(url)
        let (root, children) = MeetingConversation.project(entry: entry, historyURL: url, clips: [], parentID: nil)
        _ = try await engine.send(.syncMeeting(root: root, children: children))
        let turn = try #require(children.first { $0.participant != nil })
        _ = try await engine.send(.setChatPin(id: turn.id, pinned: true))
        let replyID = try #require(await engine.send(.create(parentID: root.id, title: "My note",
                                                            content: .message(role: .user, body: "Follow up."))))
        _ = try await history.renameSpeaker(0, name: "Lyn", for: url)
        let updated = try await history.readEntry(url)
        let (next, turns) = MeetingConversation.project(entry: updated, historyURL: url, clips: [], parentID: nil)
        _ = try await engine.send(.syncMeeting(root: next, children: turns))
        let snapshot = await engine.snapshot()
        try snapshot.validate()
        #expect(snapshot.node(replyID)?.content.text == "Follow up.")
        #expect(snapshot.node(turn.id)?.participant?.name == "Lyn")
        #expect(snapshot.node(turn.id)?.chatPin?.isPinned == true)
        #expect(snapshot.nodes.filter { $0.id == root.id }.count == 1)
        let roundTrip = try WireCodec.decoder().decode(WorkspaceSnapshot.self, from: WireCodec.encoder().encode(snapshot))
        #expect(roundTrip.node(turn.id)?.participant == snapshot.node(turn.id)?.participant)
        await engine.shutdown()
    }
    @Test func participantOnlyChangesInvalidatePreparedTranscript() async throws {
        let (directory, history, url) = try await fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let entry = try await history.readEntry(url)
        let (root, children) = MeetingConversation.project(entry: entry, historyURL: url, clips: [], parentID: nil)
        var snapshot = WorkspaceSnapshot(nodes: [root] + children)
        let preparer = NotebookPreparer()
        _ = await preparer.prepare(root: root, snapshot: snapshot, index: WorkspaceIndex(snapshot), width: 600)
        let index = try #require(snapshot.nodes.firstIndex { $0.participant != nil })
        snapshot.nodes[index].participant?.name = "Corrected name"
        let prepared = await preparer.prepare(root: root, snapshot: snapshot,
                                             index: WorkspaceIndex(snapshot), width: 600)
        var frame = DisplayList(width: 600, height: 1000)
        prepared.draw(snapshot: snapshot, in: Rect(0, 0, 600, 1000), scroll: 0, into: &frame)
        #expect(frame.textDocuments.contains { $0.text.contains("Corrected name") })
        #expect(await preparer.preparationCount == 2)
    }
    @Test func exportedClipsHaveExactRangesAndPreserveOverlap() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = try AudioRecordingFile(sampleRate: 16_000)
        try await writer.append((0..<32_000).map { Float($0) / 32_000 })
        let source = await writer.finish()
        defer { try? FileManager.default.removeItem(at: source) }
        let segments: [SpeakerSegment] = [.init(speaker: 0, start: 0.2, end: 1.1),
                                          .init(speaker: 1, start: 0.8, end: 1.8)]
        let clips = try MeetingAudioClips.export(audio: source, segments: segments, directory: directory)
        let first = try PCMRecording.read(clips[0].url)
        let second = try PCMRecording.read(clips[1].url)
        #expect(first.samples.count == 14_400)
        #expect(second.samples.count == 16_000)
        #expect(abs(first.samples[0] - 0.1) < 0.0001)
        #expect(abs(second.samples[0] - 0.4) < 0.0001)
        #expect(try MeetingAudioClips.export(audio: source, segments: segments, directory: directory).map(\.url) == clips.map(\.url))
    }
}
