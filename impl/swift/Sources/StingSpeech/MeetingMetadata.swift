import Foundation

public struct MeetingMetadata: Codable, Sendable, Equatable {
    public var isRecording: Bool?
    public var capturedSeconds: Double?
    public var recordingIssue: String?
    public var audioStart: Double?
    var continuationCount: Int?
    var recoveredTurnIndices: [Int]?
    public let fallbackTitle: String
    public var suggestedTitle: String?
    public var confirmedTitle: String?
    public var title: String { confirmedTitle ?? suggestedTitle ?? fallbackTitle }

    public init(transcript: String) {
        fallbackTitle = Self.title(from: transcript)
    }
    public static func title(from transcript: String) -> String {
        let words = transcript.split(whereSeparator: { $0.isWhitespace }).prefix(12)
        let title = words.joined(separator: " ")
        return title.isEmpty ? "Untitled meeting" : String(title.prefix(100))
    }
}

extension DictationHistory.Entry {
    package func continuing(text newText: String, duration newDuration: Double,
                            offset: Double, report: SpeakerDiarization?) -> Self {
        let combinedText = [text, newText].filter { !$0.isEmpty }.joined(separator: "\n\n")
        var metadata = meeting ?? MeetingMetadata(transcript: combinedText)
        metadata.continuationCount = max(0, min(metadata.continuationCount ?? 0, 100_000)) + 1
        metadata.recordingIssue = nil
        let combinedReport = continuedReport(with: report, offset: offset)
        return Self(version: version, id: id, createdAt: createdAt, duration: duration + newDuration,
                    text: combinedText, audioFile: audioFile, diarization: combinedReport, meeting: metadata)
    }

    package func continuedReport(with report: SpeakerDiarization?, offset: Double) -> SpeakerDiarization {
        let previous = diarization?.segments ?? []
        let speakerOffset = previous.map(\.speaker).max().map { $0 + 1 } ?? 0
        let added = (report?.segments ?? []).map {
            SpeakerSegment(speaker: $0.speaker + speakerOffset, start: $0.start + offset,
                           end: $0.end + offset, text: $0.text)
        }
        let complete = diarization?.status == .complete && report?.status == .complete
            && (text.isEmpty || previous.contains { $0.text?.isEmpty == false })
        var combined = SpeakerDiarization(status: complete ? .complete : .pending,
                                          segments: previous + added)
        let names = (report?.identities ?? []).map { identity in
            SpeakerIdentity(speaker: identity.speaker + speakerOffset, suggestedName: identity.suggestedName,
                confidence: identity.confidence, evidence: identity.evidence.map {
                    .init(segment: $0.segment + previous.count, reason: $0.reason)
                }, confirmedName: identity.confirmedName)
        }
        combined.identities = (diarization?.identities ?? []) + names
        return combined
    }
}

public struct MeetingRecord: Sendable {
    public let url: URL
    public let entry: DictationHistory.Entry
    public var title: String { entry.meeting?.title ?? MeetingMetadata.title(from: entry.text) }
    public var speakers: String {
        guard let diarization = entry.diarization, !diarization.segments.isEmpty else { return "—" }
        return Set(diarization.segments.map(\.speaker)).sorted().map { speaker in
            diarization.identities?.first { $0.speaker == speaker }?.displayName
                ?? "Speaker \(speaker + 1)"
        }.joined(separator: ", ")
    }
    public var status: String {
        switch entry.diarization?.status {
        case .complete: "Ready"
        case .pending: "Analysis incomplete"
        case .failed: "Analysis failed"
        case nil: "Saved"
        }
    }
    public var duration: String {
        guard entry.duration.isFinite, entry.duration >= 0, entry.duration < 1_000_000 else { return "—" }
        let seconds = Int(entry.duration)
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

public extension SpeakerDiarization {
    func decodingMeetingTitle(_ json: String) throws -> String? {
        struct Response: Decodable { let title: String? }
        guard json.utf8.count <= 65_536 else { throw SpeechError.invalidAudio }
        let title = try JSONDecoder().decode(Response.self, from: Data(json.utf8)).title?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let title else { return nil }
        guard !title.isEmpty, title.count <= 120, !title.contains(where: \.isNewline) else {
            throw SpeechError.invalidAudio
        }
        return title
    }
}

public extension DictationHistory.Entry {
    var meetingDocument: String {
        let title = meeting?.title ?? MeetingMetadata.title(from: text)
        let seconds = max(0, Int(duration.isFinite ? min(duration, 1_000_000) : 0))
        let clock = String(format: "%02d:%02d", seconds / 60, seconds % 60)
        let state: String
        switch diarization?.status {
        case .complete: state = "Speaker analysis complete"
        case .pending: state = "Speaker analysis incomplete"
        case .failed: state = diarization?.error ?? "Speaker analysis failed"
        case nil: state = "Recording saved"
        }
        let body: String
        if let diarization, !diarization.segments.isEmpty {
            body = diarization.transcriptText
        } else {
            body = "00:00–\(clock) · Speaker labels pending\n\n" + text
        }
        return "# \(title)\n\nDuration: \(clock) · \(state)\n\n" + body + "\n"
    }
}
