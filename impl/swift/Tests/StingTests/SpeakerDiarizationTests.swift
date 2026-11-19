import Foundation
import Testing
import StingSpeech

struct SpeakerDiarizationTests {
    private func frames(_ count: Int, speakers: [Int]) -> [Float] {
        (0..<count * 8).map { speakers.contains($0 % 8) ? 0.9 : 0.1 }
    }
    @Test func segmentCrossingChunksIsPreservedAndOverlapIsAllowed() throws {
        var activity = SpeakerActivityAccumulator()
        try activity.append(probabilities: frames(15, speakers: [0]), frameCount: 15)
        try activity.append(probabilities: frames(15, speakers: [0, 1]), frameCount: 15)
        try activity.append(probabilities: frames(15, speakers: [1]), frameCount: 15)
        let result = activity.finish(duration: 0.45)
        #expect(
            result == [
                .init(speaker: 0, start: 0, end: 0.3), .init(speaker: 1, start: 0.15, end: 0.45),
            ])
    }
    @Test func malformedProbabilitiesAndInvalidMetadataAreRejected() throws {
        var activity = SpeakerActivityAccumulator()
        #expect(throws: (any Error).self) {
            try activity.append(probabilities: [.nan], frameCount: 1)
        }
        #expect(throws: (any Error).self) {
            try SpeakerDiarization(
                status: .complete, segments: [.init(speaker: 8, start: 0, end: 1)]
            ).validate(duration: 2)
        }
    }
    @Test func shortNoiseIsDroppedAndFinalSegmentIsClamped() throws {
        var activity = SpeakerActivityAccumulator()
        try activity.append(probabilities: frames(5, speakers: [0]), frameCount: 5)
        try activity.append(probabilities: frames(25, speakers: [1]), frameCount: 25)
        #expect(activity.finish(duration: 0.28) == [.init(speaker: 1, start: 0.05, end: 0.28)])
    }
    @Test func historyEnrichmentPreservesTranscriptAndCannotResurrectDeletedEntry() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        let entry = try await history.save(text: "Original text", duration: 1)
        let result = SpeakerDiarization(
            status: .complete,
            segments: [.init(speaker: 0, start: 0, end: 1, text: "Original text")])
        try await history.setDiarization(result, for: entry)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let saved = try decoder.decode(DictationHistory.Entry.self, from: Data(contentsOf: entry))
        #expect(saved.text == "Original text" && saved.diarization == result)
        try await history.discard(entry)
        do {
            try await history.setDiarization(result, for: entry)
            Issue.record("Deleted entry was recreated")
        } catch {}
        #expect(!FileManager.default.fileExists(atPath: entry.path))
    }
}
