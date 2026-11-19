import Foundation

public struct SpeakerIdentity: Codable, Sendable, Equatable {
    public enum Confidence: String, Codable, Sendable { case low, medium, high }
    public struct Evidence: Codable, Sendable, Equatable {
        public let segment: Int
        public let reason: String
        public init(segment: Int, reason: String) { self.segment = segment; self.reason = reason }
    }
    public let speaker: Int
    public var suggestedName: String?
    public var confidence: Confidence?
    public var evidence: [Evidence]
    public var confirmedName: String?
    public init(speaker: Int, suggestedName: String? = nil, confidence: Confidence? = nil,
                evidence: [Evidence] = [], confirmedName: String? = nil) {
        self.speaker = speaker
        self.suggestedName = suggestedName
        self.confidence = confidence
        self.evidence = evidence
        self.confirmedName = confirmedName
    }
    public var displayName: String {
        if let confirmedName { return confirmedName }
        if let suggestedName { return suggestedName + "?" }
        return "Speaker \(speaker + 1)"
    }
}

public extension SpeakerDiarization {
    /// Model output only supplies suggestions. Confirmed names are never read
    /// from it, and references must point to this recording's actual segments.
    func decodingSuggestions(_ json: String) throws -> [SpeakerIdentity] {
        struct Response: Decodable { let speakers: [SpeakerIdentity] }
        guard json.utf8.count <= 65_536 else { throw SpeechError.invalidAudio }
        let response = try JSONDecoder().decode(Response.self, from: Data(json.utf8))
        guard response.speakers.count <= 8,
              Set(response.speakers.map(\.speaker)).count == response.speakers.count else {
            throw SpeechError.invalidAudio
        }
        let validSpeakers = Set(segments.map(\.speaker))
        return try response.speakers.map { value in
            guard validSpeakers.contains(value.speaker),
                  let name = value.suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, name.count <= 80, !name.contains("\n"),
                  value.confidence != nil, !value.evidence.isEmpty, value.evidence.count <= 16,
                  value.evidence.allSatisfy({ segments.indices.contains($0.segment)
                      && !$0.reason.isEmpty && $0.reason.count <= 500 }) else {
                throw SpeechError.invalidAudio
            }
            return SpeakerIdentity(speaker: value.speaker, suggestedName: name,
                                   confidence: value.confidence, evidence: value.evidence)
        }
    }

    func namingInput() throws -> String {
        struct Segment: Encodable { let index: Int; let speaker: Int; let text: String }
        let input = segments.enumerated().map {
            Segment(index: $0.offset, speaker: $0.element.speaker, text: $0.element.text ?? "")
        }
        let data = try JSONEncoder().encode(input)
        guard data.count <= 180_000 else { throw SpeechError.invalidAudio }
        return String(decoding: data, as: UTF8.self)
    }

    var transcriptText: String {
        segments.map { segment in
            let name = identities?.first { $0.speaker == segment.speaker }?.displayName
                ?? "Speaker \(segment.speaker + 1)"
            let seconds = Int(segment.start)
            let end = Int(segment.end)
            return String(format: "%02d:%02d–%02d:%02d", seconds / 60, seconds % 60, end / 60, end % 60)
                + "  " + name + "\n" + (segment.text ?? "")
        }.joined(separator: "\n\n")
    }
}
