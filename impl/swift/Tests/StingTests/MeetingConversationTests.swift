import AVFoundation
import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingRender
import StingSpeech

struct MeetingConversationTests {
    @Test func interruptedMeetingPlaysRetainedAudioWithoutAHistoryPointer() throws {
        let url = URL(fileURLWithPath: "/tmp/synthetic-meeting.json")
        let audio = URL(fileURLWithPath: "/tmp/synthetic-meeting.caf")
        let entry = DictationHistory.Entry(id: UUID(), createdAt: Date(), duration: 2, text: "Hello.",
            meeting: .init(transcript: "Hello."))
        var (root, children) = MeetingConversation.project(
            entry: entry, historyURL: url, clips: [], parentID: nil, recording: audio)
        root.meetingSource?.historyPath = nil
        children = children.map { child in
            var child = child
            child.meetingSource?.historyPath = nil
            return child
        }
        let snapshot = WorkspaceSnapshot(nodes: [root] + children)
        let notebook = Notebook(root: root, snapshot: snapshot)
        for viewport in [Rect(0, 0, 760, 400), Rect(0, 0, 144, 85)] {
            var frame = DisplayList(width: viewport.width, height: viewport.height)
            notebook.draw(snapshot: snapshot, in: viewport, scroll: 0, into: &frame)
            let play = try #require(frame.hits.first { $0.action == .audioPlayback })
            #expect(play.value == root.id + ":recording" && viewport.contains(play.rect))
            #expect(frame.inlineMedia?.map(\.source) == [audio.path])
            #expect(!frame.hits.contains { $0.action == .meetingRecording })
        }
        let viewport = Rect(0, 0, 760, 400)
        for capture in [MeetingCaptureDisplay.starting, .recording(levels: []), .saving] {
            var frame = DisplayList(width: viewport.width, height: viewport.height)
            notebook.draw(snapshot: snapshot, in: viewport, scroll: 0, meetingCapture: capture, into: &frame)
            #expect(!frame.hits.contains { $0.action == .audioPlayback })
        }
    }

    @Test func restorationRepairsOlderWorkspaceMeetingsOutsideTheRecentHistoryLimit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        let old = try await history.save(text: "Older meeting", duration: 1, isMeeting: true,
            createdAt: Date(timeIntervalSince1970: 0))
        for index in 1...21 {
            try await history.save(text: "Meeting \(index)", duration: 1, isMeeting: true,
                createdAt: Date(timeIntervalSince1970: Double(index)))
        }
        var entry = try await history.readEntry(old)
        entry.meeting?.isRecording = true
        let (root, children) = MeetingConversation.project(
            entry: entry, historyURL: old, clips: [], parentID: nil)
        let records = try await history.meetings()
        let empty = WorkspaceIndex(.init())
        #expect(MeetingConversation.restorationRecords(records, index: empty).count == 20)
        let index = WorkspaceIndex(.init(nodes: [root] + children))
        let repairs = MeetingConversation.restorationRecords(records, index: index)
        #expect(repairs.first?.entry.id == entry.id)
        #expect(repairs.count == 21)
        let restored = try #require(repairs.first)
        let (savedRoot, savedChildren) = MeetingConversation.project(
            entry: restored.entry, historyURL: restored.url, clips: [], parentID: nil)
        let snapshot = WorkspaceSnapshot(nodes: [savedRoot] + savedChildren)
        let viewport = Rect(0, 0, 600, 300)
        var frame = DisplayList(width: viewport.width, height: viewport.height)
        Notebook(root: savedRoot, snapshot: snapshot)
            .draw(snapshot: snapshot, in: viewport, scroll: 0, into: &frame)
        #expect(frame.hits.contains {
            $0.action == .meetingRecording && MeetingRecordingTarget.decode($0.value)?.action == .resume
        })
    }

    @Test func resumeRebuildsAnInterruptedMeetingAndAppendsAudioUnderTheSameID() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        var report = SpeakerDiarization(status: .pending, segments: [
            .init(speaker: 0, start: 0, end: 1, text: "First"),
            .init(speaker: 0, start: 1, end: 2, text: "speaker"),
            .init(speaker: 1, start: 2, end: 3, text: "Second speaker."),
        ])
        report.identities = [.init(speaker: 1, suggestedName: "Sam")]
        let id = UUID()
        var metadata = MeetingMetadata(transcript: "Project review")
        metadata.isRecording = true
        let live = DictationHistory.Entry(id: id, createdAt: Date(timeIntervalSince1970: 42),
            duration: 3, text: "", diarization: report, meeting: metadata)
        let (root, children) = MeetingConversation.project(entry: live,
            historyURL: directory.appendingPathComponent("transient.json"), clips: [], parentID: nil)
        let snapshot = WorkspaceSnapshot(nodes: [root] + children)
        let recovered = try #require(MeetingConversation.interruptedEntry(
            root: root, index: WorkspaceIndex(snapshot)))
        let (url, baseline) = try await history.restoreInterruptedMeeting(recovered)
        #expect(baseline.id == id && baseline.duration == 3)
        let capture = try AudioRecordingFile(sampleRate: 16_000)
        try await capture.append(Array(repeating: 0.25, count: 16_000))
        let recorded = await capture.finish()
        defer { try? FileManager.default.removeItem(at: recorded) }
        let next = SpeakerDiarization(status: .complete, segments: [
            .init(speaker: 0, start: 0, end: 1, text: "Continued."),
        ])
        _ = try await history.appendMeeting(at: url, text: "Continued.", duration: 1,
            audio: recorded, report: next, issue: nil)
        let (_, saved) = try await history.restoreInterruptedMeeting(recovered)
        #expect(saved.id == id && saved.duration == 4 && saved.meeting?.audioStart == 3)
        let audio = try #require(try await history.audioURL(for: url))
        #expect(try PCMRecording.read(audio).samples.count == 16_000)
        let (restored, turns) = MeetingConversation.project(entry: saved,
            historyURL: url, clips: [], parentID: nil, recording: audio)
        #expect(restored.id == root.id && restored.title == root.title && restored.createdAt == root.createdAt)
        let spoken = turns.filter { $0.participant != nil }
        #expect(spoken.map(\.id) == ["\(root.id):turn:0", "\(root.id):turn:2", "\(root.id):turn:3"])
        #expect(spoken.map { $0.content.text } == ["First speaker", "Second speaker.", "Continued."])
        #expect(spoken[1].participant?.name == "Sam" && spoken[1].participant?.isSuggested == true)
        #expect(spoken.last?.participant?.start == 3)
    }

    @Test func savedWaveformStaysVisibleAndSeeksSpeakerTimesOnTheAudioTimeline() async throws {
        let history = URL(fileURLWithPath: "/tmp/synthetic-meeting.json")
        let recording = URL(fileURLWithPath: "/tmp/synthetic-meeting.caf")
        var entry = DictationHistory.Entry(id: UUID(), createdAt: Date(), duration: 15, text: "Three turns",
            diarization: .init(status: .complete, segments: [
                .init(speaker: 0, start: 0, end: 2, text: "Before the available audio."),
                .init(speaker: 1, start: 4, end: 10, text: String(repeating: "Long speaker turn. ", count: 55)),
                .init(speaker: 2, start: 6, end: 7, text: "Overlap."),
                .init(speaker: 1, start: 11, end: 14, text: "Last turn."),
            ]), meeting: .init(transcript: "Three turns"))
        entry.meeting?.audioStart = 5
        let (root, children) = MeetingConversation.project(entry: entry, historyURL: history,
            clips: [.init(index: 1, url: URL(fileURLWithPath: "/tmp/synthetic-turn.caf"))],
            parentID: nil, recording: recording)
        var snapshot = WorkspaceSnapshot(nodes: [root] + children)
        let viewport = Rect(0, 0, 600, 300)
        let preparer = NotebookPreparer()
        let notebook = await preparer.prepare(root: root, snapshot: snapshot,
            index: WorkspaceIndex(snapshot), width: viewport.width)
        let first = try #require(notebook.meetingTurn(atAudioTime: 0))
        #expect(first.start == 5 && first.end == 10)
        #expect(notebook.meetingTurn(atAudioTime: 1.5)?.start == 6)
        #expect(notebook.meetingTurn(atAudioTime: 2.5)?.id == first.id)
        #expect(notebook.meetingTurn(atAudioTime: 5.5) == nil)
        #expect(notebook.meetingTurns.count == 3)
        let last = try #require(notebook.meetingTurn(atAudioTime: 7))
        var frame = DisplayList(width: viewport.width, height: viewport.height)
        notebook.draw(snapshot: snapshot, in: viewport,
            scroll: notebook.meetingScrollAnchor(for: last, in: viewport),
            meetingPlayback: .init(activeTurn: last.id, hasPlayhead: true, isFollowing: false), into: &frame)
        #expect(frame.inlineMedia?.map(\.source) == [recording.path])
        #expect(frame.hits.contains { $0.action == .meetingRecording && $0.accessibility.label == "Resume recording" })
        #expect(frame.hits.contains { $0.action == .meetingFollow })
        #expect(frame.hits.contains { $0.action == .meetingSeek && PaneControlTarget.decode($0.value)?.itemID == last.id })
        #expect(frame.commands.contains { command in
            guard case .styledText(_, let runs, _, _) = command else { return false }
            return runs.first?.text == "Speaker 2" && runs.first?.ink == .accent
                && runs.last?.text.hasPrefix(" · 00:11.0") == true && runs.last?.ink == .muted
        })
        var interrupted = DisplayList(width: viewport.width, height: viewport.height)
        notebook.draw(snapshot: snapshot, in: viewport, scroll: 0,
            meetingCapture: .interrupted, into: &interrupted)
        #expect(interrupted.inlineMedia?.map(\.source) == [recording.path])
        #expect(interrupted.hits.contains {
            $0.action == .meetingRecording && MeetingRecordingTarget.decode($0.value)?.action == .resume
        })
        let index = try #require(snapshot.nodes.firstIndex { $0.id == root.id + ":recording" })
        snapshot.nodes[index].content = .artifact(path: "/tmp/replacement.caf")
        let replacement = await preparer.prepare(root: root, snapshot: snapshot,
            index: WorkspaceIndex(snapshot), width: viewport.width)
        #expect(replacement.meetingRecording?.path == "/tmp/replacement.caf")
    }

    @Test func manualReadPositionStaysUntilReturningToThePlayhead() {
        var follow = MeetingPlaybackFollow()
        follow.manualScroll(from: 100, to: 100, playhead: 100)
        #expect(follow.isFollowing)
        follow.manualScroll(from: 100, to: 148, playhead: 100)
        follow.manualScroll(from: 148, to: 132, playhead: 110)
        #expect(!follow.isFollowing)
        follow.manualScroll(from: 132, to: 111, playhead: 110)
        #expect(follow.isFollowing)
        follow.manualScroll(from: 111, to: 180, playhead: nil)
        #expect(!follow.isFollowing)
        follow.snapBack()
        #expect(follow.isFollowing)
    }

    @Test func liveBarKeepsTheMeterCompactAndDiagnosticsOutOfTheTranscript() throws {
        var entry = DictationHistory.Entry(id: UUID(), createdAt: Date(), duration: 3, text: "",
            diarization: .init(status: .pending, segments: [
                .init(speaker: 0, start: 0, end: 1, text: "A speaker turn."),
                .init(speaker: 1, start: 1, end: 2),
            ]), meeting: .init(transcript: ""))
        entry.meeting?.isRecording = true
        let (root, children) = MeetingConversation.project(entry: entry,
            historyURL: URL(fileURLWithPath: "/tmp/synthetic-meeting.json"), clips: [], parentID: nil)
        var snapshot = WorkspaceSnapshot(nodes: [root] + children)
        let status = try #require(snapshot.nodes.firstIndex { $0.id == root.id + ":status" })
        let diagnostics = "Audio 3.0s · model load 0.1s"
        snapshot.nodes[status].content = .note(body: "Recording live · speaker labels are provisional\n\n" + diagnostics)
        snapshot.nodes.append(ResourceNode(id: "user-note", parentID: root.id, title: "My note",
            content: .note(body: "User note remains visible.")))
        let notebook = Notebook(root: root, snapshot: snapshot)
        let viewport = Rect(0, 0, 1320, 420)
        var quiet = DisplayList(width: viewport.width, height: viewport.height)
        notebook.draw(snapshot: snapshot, in: viewport, scroll: 0, meetingCapture: .recording(levels: []), into: &quiet)
        let stop = try #require(quiet.hits.first { $0.action == .meetingRecording })
        #expect(stop.rect.y < 48 && stop.accessibility.label == "Stop recording")
        let transcript = try #require(quiet.textDocuments.last)
        #expect(transcript.viewport.width == 760 && transcript.viewport.x == 280)
        #expect(transcript.text.contains("User note remains visible.") && transcript.text.contains("Transcribing…"))
        #expect(!transcript.text.contains(diagnostics))
        #expect(snapshot.nodes[status].content.text.contains(diagnostics))
        #expect(quiet.commands.contains { command in
            guard case .rounded(let rect, _, let ink) = command else { return false }
            return rect.width == 44 && rect.height == 2 && ink == .muted.opacity(0.38)
        })
        var orphan = DisplayList(width: viewport.width, height: viewport.height)
        notebook.draw(snapshot: snapshot, in: viewport, scroll: 0, into: &orphan)
        #expect(orphan.hits.contains { $0.action == .meetingRecording && $0.accessibility.label == "Resume recording" })
        var saving = DisplayList(width: viewport.width, height: viewport.height)
        notebook.draw(snapshot: snapshot, in: viewport, scroll: 0, meetingCapture: .saving, into: &saving)
        #expect(!saving.hits.contains { $0.action == .meetingRecording })
        var speaking = DisplayList(width: viewport.width, height: viewport.height)
        notebook.draw(snapshot: snapshot, in: viewport, scroll: 0,
            meetingCapture: .recording(levels: Array(repeating: 0.55, count: 8)), into: &speaking)
        let meter = speaking.commands.compactMap { command -> Rect? in
            guard case .rounded(let rect, _, let ink) = command, ink == .accent.opacity(0.8) else { return nil }
            return rect
        }
        #expect(meter.count == 8)
        #expect((meter.last?.x ?? 0) - (meter.first?.x ?? 0) <= 44)
    }

    @Test func continuingPreservesMeetingIdentityTextAndAudio() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        let first = try AudioRecordingFile(sampleRate: 16_000)
        try await first.append(Array(repeating: 0.25, count: 16_000))
        let firstAudio = await first.finish()
        defer { try? FileManager.default.removeItem(at: firstAudio) }
        let second = try AudioRecordingFile(sampleRate: 16_000)
        try await second.append(Array(repeating: -0.25, count: 16_000))
        let secondAudio = await second.finish()
        defer { try? FileManager.default.removeItem(at: secondAudio) }
        let url = try await history.save(text: "First recording.", duration: 1, audioURL: firstAudio,
                                        isMeeting: true)
        let original = try await history.readEntry(url)
        _ = try await history.renameMeeting("Project meeting", for: url)
        var firstReport = SpeakerDiarization(status: .complete, segments: [
            .init(speaker: 7, start: 0, end: 1, text: "First recording.")
        ])
        firstReport.identities = [.init(speaker: 7, confirmedName: "Alex")]
        try await history.setDiarization(firstReport, for: url)
        let secondReport = SpeakerDiarization(status: .complete, segments: [
            .init(speaker: 0, start: 0, end: 1, text: "Second recording.")
        ])
        let appended = try await history.appendMeeting(at: url, text: "Second recording.", duration: 1,
            audio: secondAudio, report: secondReport, issue: "The microphone stopped responding.")
        let saved = try await history.readEntry(url)
        #expect(saved.id == original.id && saved.createdAt == original.createdAt)
        #expect(saved.meeting?.title == "Project meeting")
        #expect(saved.text == "First recording.\n\nSecond recording.")
        #expect(saved.duration == 2)
        #expect(saved.diarization?.segments.map(\.speaker) == [7, 8])
        #expect(saved.diarization?.segments.last?.start == appended.offset)
        #expect(saved.diarization?.identities?.first?.confirmedName == "Alex")
        let audio = try #require(try await history.audioURL(for: url))
        let recording = try PCMRecording.read(audio)
        #expect(recording.samples.count == Int(appended.offset * 16_000) + 16_000)
        #expect(recording.samples[8_000] > 0.2)
        #expect(recording.samples.suffix(8_000).first == -0.25)

        await #expect(throws: CancellationError.self) {
            try await history.setDiarization(firstReport, for: url, matchingDuration: original.duration)
        }
        await #expect(throws: (any Error).self) {
            try await history.appendMeeting(at: url, text: "Unsaved", duration: 1,
                audio: directory.appendingPathComponent("missing.caf"), report: nil, issue: nil)
        }
        #expect(try await history.readEntry(url).text == saved.text)
        #expect(try await history.audioURL(for: url) == audio)
        #expect(try await history.meetings().map(\.entry.id) == [original.id])
    }

    @Test func transcriptOffersResumeWhenSavedAndStopWhenRecording() {
        let url = URL(fileURLWithPath: "/tmp/meeting.json")
        var entry = DictationHistory.Entry(id: UUID(), createdAt: Date(), duration: 2, text: "Hello.",
            meeting: .init(transcript: "Hello."))
        for live in [false, true] {
            entry.meeting?.isRecording = live
            let (root, children) = MeetingConversation.project(entry: entry, historyURL: url,
                                                               clips: [], parentID: nil)
            let snapshot = WorkspaceSnapshot(nodes: [root] + children)
            var frame = DisplayList(width: 600, height: 400)
            Notebook(root: root, snapshot: snapshot)
                .draw(snapshot: snapshot, in: Rect(0, 0, 600, 400), scroll: 0,
                    meetingCapture: live ? .recording(levels: []) : nil, into: &frame)
            #expect(frame.hits.contains {
                $0.action == .meetingRecording && MeetingRecordingTarget.decode($0.value)?.rootID == root.id
                    && MeetingRecordingTarget.decode($0.value)?.action == (live ? .stop : .resume)
                    && $0.accessibility.label == (live ? "Stop recording" : "Resume recording")
            })
        }
    }

    @Test func onlySavedSpeakerTurnsOfferDiarizationRerun() {
        var turn = ResourceNode(id: "turn", title: "Meeting turn", content: .message(role: .assistant, body: "Hi."))
        turn.participant = .init(id: 0, name: "Speaker 1", start: 0, end: 1)
        turn.meetingSource = .init(id: "meeting")
        #expect(!MessageContextMenu.items(for: turn).contains { $0.action == .rerunDiarization })
        turn.meetingSource?.historyPath = "/tmp/meeting.json"
        #expect(MessageContextMenu.items(for: turn).contains { $0.action == .rerunDiarization && $0.enabled })
        turn.participant = nil
        #expect(!MessageContextMenu.items(for: turn).contains { $0.action == .rerunDiarization })
    }

    @Test func aiContextIncludesAllSpeakersAndExcludesAssistantReplies() async throws {
        let (directory, history, url) = try await fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let entry = try await history.readEntry(url)
        let (root, turns) = MeetingConversation.project(entry: entry, historyURL: url, clips: [], parentID: nil)
        let reply = ResourceNode(id: "reply", parentID: root.id, title: "AI",
            content: .message(role: .assistant, body: "AI answer"))
        let snapshot = WorkspaceSnapshot(nodes: [root, reply] + turns)
        let context = try #require(MeetingAIContext.transcript(for: root.id, in: snapshot))
        #expect(context.contains("Morgan") && context.contains("Hello."))
        #expect(context.contains("Melina?") && context.contains("Hi."))
        #expect(context.contains("00:00.0–00:00.8"))
        #expect(!context.contains("AI answer"))
        #expect(MeetingAIContext.transcript(for: reply.id, in: snapshot) == nil)
    }
    @Test func savedTranscriptRemainsVisibleUntilSpeakerAnalysisFinishes() {
        let url = URL(fileURLWithPath: "/tmp/meeting.json")
        let full = "First turn. Second turn."
        let segments: [SpeakerSegment] = [
            .init(speaker: 0, start: 0, end: 0.5, text: "First turn."),
            .init(speaker: 0, start: 0.7, end: 1),
            .init(speaker: 1, start: 1, end: 2)
        ]
        var entry = DictationHistory.Entry(id: UUID(), createdAt: Date(), duration: 2, text: full,
            diarization: .init(status: .pending, segments: segments), meeting: .init(transcript: full))
        let (root, pending) = MeetingConversation.project(entry: entry, historyURL: url, clips: [], parentID: nil)
        #expect(pending.contains { $0.content.text.contains("Speaker analysis incomplete · 1 of 3 detected segments processed") })
        #expect(pending.contains { $0.content.text == full })
        #expect(pending.filter { $0.participant != nil }.map(\.content.text) == [
            "First turn.", "Transcript pending for this turn.",
        ])
        let context = MeetingAIContext.transcript(for: root.id, in: .init(nodes: [root] + pending)) ?? ""
        #expect(context.contains(full) && !context.contains("Transcript pending for this turn."))
        entry.diarization = .init(status: .complete, segments: segments)
        let (_, complete) = MeetingConversation.project(entry: entry, historyURL: url, clips: [], parentID: nil)
        #expect(complete.contains { $0.content.text == "No words recognized in this turn." })
        #expect(!complete.contains { $0.content.text == "Transcript pending for this turn." })
    }

    @Test func consecutiveFragmentsShareOneTurnAndAudioClip() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = try AudioRecordingFile(sampleRate: 16_000)
        try await writer.append((0..<64_000).map { Float($0) / 64_000 })
        let source = await writer.finish()
        defer { try? FileManager.default.removeItem(at: source) }
        let segments: [SpeakerSegment] = [
            .init(speaker: 0, start: 0.2, end: 0.5, text: "Okay, it's a meeting."),
            .init(speaker: 0, start: 1.0, end: 1.5, text: "  This should be a meeting. "),
            .init(speaker: 0, start: 2.5, end: 2.8, text: "And we're ready."),
            .init(speaker: 1, start: 2.7, end: 3.1, text: "Let's begin."),
            .init(speaker: 0, start: 3.3, end: 3.8, text: "Go ahead."),
        ]
        var report = SpeakerDiarization(status: .complete, segments: segments)
        report.identities = [.init(speaker: 0, confirmedName: "Morgan"),
                             .init(speaker: 1, confirmedName: "Taylor")]
        let entry = DictationHistory.Entry(id: UUID(), createdAt: Date(), duration: 4, text: "",
            diarization: report)
        let clips = try MeetingAudioClips.export(audio: source, segments: segments, directory: directory)
        let (root, children) = MeetingConversation.project(entry: entry,
            historyURL: directory.appendingPathComponent("meeting.json"), clips: clips, parentID: nil)
        let turns = children.filter { $0.participant != nil }
        let groupedText = "Okay, it's a meeting. This should be a meeting. And we're ready."
        #expect(turns.map(\.title) == ["Morgan", "Taylor", "Morgan"])
        #expect(turns.map(\.content.text) == [groupedText, "Let's begin.", "Go ahead."])
        #expect(turns.map(\.id) == [0, 3, 4].map { root.id + ":turn:\($0)" })
        #expect(turns.first?.participant?.start == 0.2)
        #expect(turns.first?.participant?.end == 2.8)
        #expect(clips.map(\.index) == [0, 3, 4])
        #expect(children.filter { $0.content.kind == .artifact }.map(\.parentID) == turns.map { Optional($0.id) })
        let groupedClip = try #require(clips.first)
        let recording = try PCMRecording.read(groupedClip.url)
        #expect(recording.samples.count == 41_600)
        #expect(abs(recording.samples[0] - 0.05) < 0.0001)
        #expect(report.transcriptText.contains("Morgan\n" + groupedText))
        let context = MeetingAIContext.transcript(for: root.id, in: .init(nodes: [root] + children)) ?? ""
        #expect(context.contains(groupedText))
    }

    private func fixture() async throws -> (URL, DictationHistory, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let history = DictationHistory(directory: directory)
        let url = try await history.save(text: "Hello. Hi.", duration: 2, isMeeting: true)
        var report = SpeakerDiarization(status: .complete, segments: [
            .init(speaker: 0, start: 0, end: 0.8, text: "Hello."),
            .init(speaker: 1, start: 0.7, end: 2, text: "Hi."),
        ])
        report.identities = [.init(speaker: 0, confirmedName: "Morgan"),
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
        #expect(messages[0].participant?.label == "Morgan · 00:00.0–00:00.8")
        #expect(messages[1].participant?.label == "Melina? · 00:00.7–00:02.0")
        #expect(notebook.cells.filter { if case .audio = $0 { true } else { false } }.count == 2)
        var list = DisplayList(width: 700, height: 1000)
        notebook.draw(snapshot: snapshot, in: Rect(0, 0, 700, 1000), scroll: 0, into: &list)
        #expect(list.textDocuments.contains { $0.text.contains("Morgan") && $0.text.contains("Hello.") })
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
