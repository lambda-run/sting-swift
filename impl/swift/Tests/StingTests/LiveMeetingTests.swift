import Foundation
import Testing
import StingSpeech
import StingRender
import StingProtocol

struct LiveMeetingTests {
    @Test func snapshotDoesNotCloseActiveSpeakers() throws {
        var activity = SpeakerActivityAccumulator()
        try activity.append(probabilities: (0..<240).map { $0 % 8 == 0 ? 0.9 : 0.1 }, frameCount: 30)
        #expect(activity.snapshot(duration: 0.3).first?.end == 0.3)
        try activity.append(probabilities: (0..<240).map { $0 % 8 == 0 ? 0.9 : 0.1 }, frameCount: 30)
        let segments = activity.finish(duration: 0.6)
        #expect(segments.count == 1)
        #expect(segments.first?.start == 0 && segments.first?.end == 0.6)
    }
    @Test func continuousQueueStartsAtClickedTurnAndEndsOnce() {
        var queue = ConversationPlaybackQueue()
        queue.start(at: "b", sources: ["a", "b", "c", "d"])
        #expect(queue.next() == "c")
        #expect(queue.next() == "d")
        #expect(queue.next() == nil)
        queue.start(at: "a", sources: ["a", "b"])
        queue.clear()
        #expect(queue.next() == nil)
        queue.start(at: "unknown", sources: ["a"])
        #expect(queue.next() == nil)
    }
    @Test func subsecondDurationDoesNotDisplayAsZero() {
        #expect(MediaPreview.time(0.7) == "0:00.7")
        #expect(MediaPreview.time(4.2) == "0:04.2")
        #expect(MediaPreview.time(65) == "1:05")
    }
    @Test func compactMeetingAudioHasNoRepeatedCaption() {
        let root = ResourceNode(id: "chat", title: "Meeting", content: .conversation)
        var turn = ResourceNode(id: "turn", parentID: root.id, title: "Lynn",
            content: .message(role: .assistant, body: "Keep going."), status: .complete)
        turn.participant = .init(id: 0, name: "Lynn", start: 0, end: 0.62)
        var clip = ResourceNode(id: "clip", parentID: turn.id, title: "Lynn · recording",
                               content: .artifact(path: "/tmp/clip.caf"), status: .complete)
        clip.meetingSource = .init(id: "meeting")
        let snapshot = WorkspaceSnapshot(nodes: [root, turn, clip])
        let notebook = Notebook(root: root, snapshot: snapshot)
        var frame = DisplayList(width: 700, height: 1000)
        notebook.draw(snapshot: snapshot, in: Rect(0, 0, 700, 1000), scroll: 0, into: &frame)
        #expect(frame.inlineMedia?.first?.rect.height == 52)
        #expect(frame.inlineMedia?.first?.rect.width == 428)
        #expect(!frame.textDocuments.contains { $0.text.contains("recording") })
    }
    @Test func measuredTimingHasExplicitProcessingRatio() {
        let timing = MeetingTiming(audioSeconds: 10, modelLoadSeconds: 2,
            diarizationSeconds: 1, transcriptionSeconds: 3, wallSeconds: 14, updates: 4, live: true)
        #expect(timing.processingRatio == 0.4)
        #expect(timing.summary.contains("model load 2.00s"))
        #expect(timing.summary.contains("0.40×"))
    }
}
