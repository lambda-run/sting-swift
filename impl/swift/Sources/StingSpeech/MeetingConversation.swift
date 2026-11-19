import Foundation
import StingProtocol

/// Meeting turns are ordinary chat messages with optional participant metadata
/// and ordinary audio child resources. Notebook owns rendering and playback.
public enum MeetingConversation {
    public static func project(entry: DictationHistory.Entry, historyURL: URL,
                               clips: [MeetingAudioClip], parentID: String?) -> (ResourceNode, [ResourceNode]) {
        let key = entry.id.uuidString
        let id = "meeting:" + key
        let source = MeetingSource(id: key, historyPath: entry.meeting?.isRecording == true ? nil : historyURL.path)
        var root = ResourceNode(id: id, parentID: parentID,
            title: entry.meeting?.title ?? MeetingMetadata.title(from: entry.text),
            content: .conversation, status: .complete)
        root.meetingSource = source
        root.createdAt = entry.createdAt
        var nodes: [ResourceNode] = []
        func add(_ node: ResourceNode, ordinal: Int) {
            var node = node
            node.meetingSource = source
            node.createdAt = entry.createdAt.addingTimeInterval(Double(ordinal) / 1000)
            nodes.append(node)
        }
        var state: String
        switch entry.diarization?.status {
        case .complete: state = "Speaker transcript · select a name to edit it · Play continues through remaining turns"
        case .pending: state = "Identifying speakers locally…"
        case .failed: state = entry.diarization?.error ?? "Speaker analysis failed"
        case nil: state = "Recording saved · preparing speaker analysis"
        }
        if entry.meeting?.isRecording == true { state = "Recording live · speaker labels are provisional" }
        if let timing = entry.diarization?.timing {
            state += "\n\n" + timing.summary
            if let captured = entry.meeting?.capturedSeconds {
                state += String(format: " · analysis trails capture %.1fs", max(0, captured - timing.audioSeconds))
            }
        }
        add(ResourceNode(id: id + ":status", parentID: id, title: "Meeting status",
                         content: .note(body: state), status: .complete), ordinal: 0)
        guard let report = entry.diarization, !report.segments.isEmpty else {
            add(ResourceNode(id: id + ":pending", parentID: id, title: "Transcript",
                content: .message(role: .assistant, body: entry.text), status: .complete), ordinal: 1)
            return (root, nodes)
        }
        let paths = Dictionary(uniqueKeysWithValues: clips.map { ($0.index, $0.url) })
        for (index, segment) in report.segments.enumerated() {
            let identity = report.identities?.first { $0.speaker == segment.speaker }
            let name = identity?.confirmedName ?? identity?.suggestedName ?? "Speaker \(segment.speaker + 1)"
            let turnID = id + ":turn:\(index)"
            var turn = ResourceNode(id: turnID, parentID: id, title: name,
                content: .message(role: .assistant, body: segment.text?.isEmpty == false
                                  ? segment.text! : "Transcribing this turn…"), status: .complete)
            turn.participant = MessageParticipant(id: segment.speaker, name: name,
                isSuggested: identity?.confirmedName == nil && identity?.suggestedName != nil,
                start: segment.start, end: segment.end)
            add(turn, ordinal: index + 1)
            if let clip = paths[index] {
                add(ResourceNode(id: turnID + ":audio", parentID: turnID,
                    title: "\(name) · recording", content: .artifact(path: clip.path),
                    status: .complete), ordinal: index + 1)
            }
        }
        return (root, nodes)
    }
}
