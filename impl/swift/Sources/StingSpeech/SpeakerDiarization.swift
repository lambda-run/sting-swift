import Foundation

/// Speaker indices are local to one recording, not verified personal identities.
public struct SpeakerSegment: Codable, Sendable, Equatable {
    static let textByteLimit = 262_144

    public let speaker: Int
    public let start: Double
    public let end: Double
    public let text: String?
    public init(speaker: Int, start: Double, end: Double, text: String? = nil) {
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct SpeakerDiarization: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case pending, complete, failed }
    public let status: Status
    public let segments: [SpeakerSegment]
    public let error: String?
    public var timing: MeetingTiming?
    public var identities: [SpeakerIdentity]?
    public init(status: Status, segments: [SpeakerSegment] = [], error: String? = nil) {
        self.status = status
        self.segments = segments
        self.error = error
        self.identities = nil
    }
    public func validate(duration: Double) throws {
        try validate(duration: duration, speakerLimit: 8)
    }

    func validate(duration: Double, speakerLimit: Int) throws {
        guard segments.count <= 100_000, duration.isFinite, duration >= 0,
            status != .failed || segments.isEmpty,
            segments.allSatisfy({
                (0..<speakerLimit).contains($0.speaker) && $0.start.isFinite && $0.end.isFinite
                    && $0.start >= 0 && $0.end > $0.start && $0.end <= duration + 0.1
                    && ($0.text?.utf8.count ?? 0) <= SpeakerSegment.textByteLimit
            })
        else { throw SpeechError.invalidAudio }
        if let identities {
            let speakers = Set(segments.map(\.speaker))
            guard identities.count <= speakerLimit,
                  Set(identities.map(\.speaker)).count == identities.count,
                  identities.allSatisfy({ identity in
                      speakers.contains(identity.speaker)
                          && (identity.confirmedName?.count ?? 0) <= 80
                          && (identity.suggestedName?.count ?? 0) <= 80
                          && identity.evidence.count <= 16
                          && identity.evidence.allSatisfy {
                              segments.indices.contains($0.segment) && $0.reason.count <= 500
                          }
                  }) else { throw SpeechError.invalidAudio }
        }
    }
}

/// A transcript turn groups consecutive activity from one speaker, including
/// the pauses between fragments. The first segment's index anchors its ID.
struct SpeakerTurn {
    let index: Int
    let speaker: Int
    let start: Double
    var end: Double
    var text: String
    var isPending: Bool

    static func group(_ segments: [SpeakerSegment]) -> [Self] {
        var turns: [Self] = []
        var textBytes = 0
        for (index, segment) in segments.enumerated().sorted(by: { $0.element.start < $1.element.start }) {
            let text = segment.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let separator = textBytes > 0 && !text.isEmpty ? " " : ""
            let addedBytes = separator.utf8.count + text.utf8.count
            if let last = turns.indices.last, turns[last].speaker == segment.speaker,
                textBytes + addedBytes <= SpeakerSegment.textByteLimit
            {
                turns[last].end = max(turns[last].end, segment.end)
                turns[last].text += separator + text
                turns[last].isPending = turns[last].isPending || segment.text == nil
                textBytes += addedBytes
            } else {
                turns.append(Self(index: index, speaker: segment.speaker, start: segment.start,
                                  end: segment.end, text: text, isPending: segment.text == nil))
                textBytes = text.utf8.count
            }
        }
        return turns
    }
}

/// Join activity across model chunk boundaries without retaining the probability matrix.
public struct SpeakerActivityAccumulator: Sendable {
    private var starts = [Int?](repeating: nil, count: 8)
    private var frames = 0
    private var segments: [SpeakerSegment] = []
    public init() {}
    public mutating func append(probabilities: [Float], frameCount: Int) throws {
        guard frameCount >= 0, frameCount <= Int.max / 8,
            probabilities.count == frameCount * 8
        else { throw SpeechError.invalidAudio }
        for frame in 0..<frameCount {
            for speaker in 0..<8 {
                let value = probabilities[frame * 8 + speaker]
                guard value.isFinite else { throw SpeechError.invalidAudio }
                if value > 0.5 {
                    if starts[speaker] == nil { starts[speaker] = frames + frame }
                } else {
                    close(speaker, at: frames + frame)
                }
            }
        }
        frames += frameCount
    }
    public func snapshot(duration: Double) -> [SpeakerSegment] {
        var copy = self
        return copy.finish(duration: duration)
    }
    public mutating func finish(duration: Double) -> [SpeakerSegment] {
        for speaker in 0..<8 { close(speaker, at: frames) }
        return segments.compactMap { segment in
            let end = min(duration, segment.end)
            return end > segment.start
                ? SpeakerSegment(speaker: segment.speaker, start: segment.start, end: end) : nil
        }.sorted { $0.start == $1.start ? $0.speaker < $1.speaker : $0.start < $1.start }
    }
    private mutating func close(_ speaker: Int, at frame: Int) {
        guard let start = starts[speaker] else { return }
        if frame - start >= 20 {
            segments.append(
                SpeakerSegment(
                    speaker: speaker, start: Double(start) / 100, end: Double(frame) / 100))
        }
        starts[speaker] = nil
    }
}
