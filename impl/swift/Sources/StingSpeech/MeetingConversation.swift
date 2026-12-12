import Foundation
import StingProtocol

/// Meeting turns are ordinary chat messages with optional participant metadata
/// and ordinary audio child resources. Notebook owns rendering and playback.
public enum MeetingConversation {
    package static func interruptedEntry(root: ResourceNode, index: WorkspaceIndex) -> DictationHistory.Entry? {
        guard let source = root.meetingSource, let id = UUID(uuidString: source.id),
            root.id == "meeting:" + source.id, root.content == .conversation
        else { return nil }
        let prefix = root.id + ":turn:"
        let turns = index.children(of: root.id).compactMap { node -> (Int, MessageParticipant, String)? in
            guard node.meetingSource?.id == source.id, let participant = node.participant,
                node.id.hasPrefix(prefix), let ordinal = Int(node.id.dropFirst(prefix.count)),
                (0..<1_000_000).contains(ordinal)
            else { return nil }
            return (ordinal, participant, node.content.text)
        }.sorted { $0.0 < $1.0 }
        let pending = index.node(root.id + ":pending")
        let transcript = pending?.meetingSource?.id == source.id ? pending?.content.text ?? "" : ""
        let text = transcript == "No transcript yet." ? "" : transcript
        var metadata = MeetingMetadata(transcript: text)
        metadata.confirmedTitle = root.title
        metadata.recoveredTurnIndices = turns.map { $0.0 }
        metadata.continuationCount = turns.map { $0.1.id }.max().map { $0 / 8 }
        let segments = turns.map { _, participant, body in
            let words: String? = switch body {
            case "Transcript pending for this turn.": nil
            case "No words recognized in this turn.": ""
            default: body
            }
            return SpeakerSegment(speaker: participant.id, start: participant.start, end: participant.end, text: words)
        }
        var report = SpeakerDiarization(status: .pending, segments: segments)
        var seen = Set<Int>()
        report.identities = turns.compactMap { _, participant, _ in
            guard seen.insert(participant.id).inserted else { return nil }
            return SpeakerIdentity(speaker: participant.id,
                suggestedName: participant.isSuggested ? participant.name : nil,
                confirmedName: participant.isSuggested ? nil : participant.name)
        }
        return .init(id: id, createdAt: root.createdAt, duration: segments.map(\.end).max() ?? 0,
            text: text, diarization: report, meeting: metadata)
    }

    package static func restorationRecords(
        _ records: [MeetingRecord], index: WorkspaceIndex
    ) -> [MeetingRecord] {
        let stale = records.filter { record in
            let rootID = "meeting:" + record.entry.id.uuidString
            guard let source = index.node(rootID)?.meetingSource,
                source.id == record.entry.id.uuidString
            else { return false }
            return source.historyPath != record.url.path
                || (record.entry.audioFile != nil && index.node(rootID + ":recording") == nil)
        }
        let repaired = Set(stale.map(\.entry.id))
        return stale + records.prefix(20).reversed().filter { !repaired.contains($0.entry.id) }
    }

    public static func project(entry: DictationHistory.Entry, historyURL: URL,
                               clips: [MeetingAudioClip], parentID: String?,
                               recording: URL? = nil) -> (ResourceNode, [ResourceNode]) {
        let key = entry.id.uuidString
        let id = "meeting:" + key
        let isRecording = entry.meeting?.isRecording == true
        let recording = isRecording ? nil : recording
        let source = MeetingSource(id: key, historyPath: isRecording ? nil : historyURL.path,
                                   audioStart: entry.meeting?.audioStart)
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
        case .complete:
            state = recording == nil
                ? "Speaker transcript · select a name to edit it · Play continues through remaining turns"
                : "Speaker transcript · select a turn to seek in the recording"
        case .pending:
            let segments = entry.diarization?.segments ?? []
            state = "Speaker analysis incomplete"
            if !segments.isEmpty {
                state += " · \(segments.filter { $0.text != nil }.count) of \(segments.count) detected segments processed"
            }
        case .failed: state = entry.diarization?.error ?? "Speaker analysis failed"
        case nil: state = "Recording saved · speaker analysis pending"
        }
        if isRecording { state = "Recording live · speaker labels are provisional" }
        if let issue = entry.meeting?.recordingIssue { state = issue + "\n\n" + state }
        if let timing = entry.diarization?.timing {
            state += "\n\n" + timing.summary
            if entry.diarization?.status == .pending, entry.meeting?.isRecording != true {
                state += String(format: " · %.1fs recorded", entry.duration)
            }
            if let captured = entry.meeting?.capturedSeconds {
                state += String(format: " · analysis trails capture %.1fs", max(0, captured - timing.audioSeconds))
            }
        }
        add(ResourceNode(id: id + ":status", parentID: id, title: "Meeting status",
                         content: .note(body: state), status: .complete), ordinal: 0)
        let report = entry.diarization
        let turns = SpeakerTurn.group(report?.segments ?? [])
        let needsFullTranscript = report?.status == .pending || turns.allSatisfy { $0.text.isEmpty }
        let showRecording = recording != nil && (needsFullTranscript || clips.isEmpty)
        if turns.isEmpty || showRecording || (needsFullTranscript && !entry.text.isEmpty
            && (entry.meeting?.isRecording != true || (entry.meeting?.continuationCount ?? 0) > 0)) {
            let body = entry.text.isEmpty ? "No transcript yet." : entry.text
            add(ResourceNode(id: id + ":pending", parentID: id, title: "Transcript",
                content: .message(role: .assistant, body: body), status: .complete), ordinal: 1)
        }
        if let recording {
            add(ResourceNode(id: id + ":recording", parentID: showRecording ? id + ":pending" : id,
                title: "Full recording", content: .artifact(path: recording.path), status: .complete), ordinal: 1)
        }
        guard let report, !turns.isEmpty else { return (root, nodes) }
        let paths = Dictionary(uniqueKeysWithValues: clips.map { ($0.index, $0.url) })
        let recovered = entry.meeting?.recoveredTurnIndices ?? []
        let validIndices = recovered.count <= report.segments.count
            && recovered.enumerated().allSatisfy { index, value in
                (0..<1_000_000).contains(value) && (index == 0 || recovered[index - 1] < value)
            }
        let originalIndices = validIndices ? recovered : []
        let newIndexOffset = (originalIndices.last ?? -1) + 1 - originalIndices.count
        for (ordinal, speech) in turns.enumerated() {
            let identity = report.identities?.first { $0.speaker == speech.speaker }
            let name = identity?.confirmedName ?? identity?.suggestedName ?? "Speaker \(speech.speaker + 1)"
            let index = originalIndices.indices.contains(speech.index)
                ? originalIndices[speech.index] : speech.index + newIndexOffset
            let turnID = id + ":turn:\(index)"
            let body: String
            if !speech.text.isEmpty { body = speech.text }
            else if speech.isPending && report.status == .pending { body = "Transcript pending for this turn." }
            else { body = "No words recognized in this turn." }
            var turn = ResourceNode(id: turnID, parentID: id, title: name,
                content: .message(role: .assistant, body: body), status: .complete)
            turn.participant = MessageParticipant(id: speech.speaker, name: name,
                isSuggested: identity?.confirmedName == nil && identity?.suggestedName != nil,
                start: speech.start, end: speech.end)
            add(turn, ordinal: ordinal + 2)
            if let clip = paths[speech.index] {
                add(ResourceNode(id: turnID + ":audio", parentID: turnID,
                    title: "\(name) · recording", content: .artifact(path: clip.path),
                    status: .complete), ordinal: ordinal + 2)
            }
        }
        return (root, nodes)
    }
}
