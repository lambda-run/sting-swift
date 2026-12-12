import Darwin
import Foundation
import Testing
import StingSpeech
import StingProtocol
import StingProviders

struct MeetingModeTests {
    @Test func doubleTapLatchesSameRecordingAndNextTapStops() {
        var state = DictationGestureState()
        #expect(state.sample(held: true, at: 1) == .begin)
        #expect(state.sample(held: false, at: 1.1) == .release)
        #expect(state.sample(held: true, at: 1.22) == .latch)
        #expect(state.isLatched)
        #expect(state.sample(held: false, at: 1.3) == nil)
        #expect(state.isLatched)
        #expect(state.sample(held: false, at: 4) == nil)
        #expect(state.sample(held: true, at: 5) == .stop)
        #expect(!state.isLatched)
        #expect(state.sample(held: false, at: 5.1) == nil)
    }
    @Test func longDictationOnlyResumesWithoutBecomingAMeeting() {
        var state = DictationGestureState()
        #expect(state.sample(held: true, at: 1) == .begin)
        #expect(state.sample(held: false, at: 30) == .release)
        #expect(state.sample(held: true, at: 30.5) == .resume)
        #expect(!state.isLatched)
        #expect(state.sample(held: false, at: 40) == .release)
        #expect(state.sample(held: true, at: 40.2) == .resume)
    }
    @Test func noiseAndStaleSamplesCannotLatchOrRestartCancelledRecording() {
        var state = DictationGestureState()
        #expect(state.sample(held: true, at: 1) == .begin)
        #expect(state.sample(held: false, at: 1.1) == .release)
        #expect(state.sample(held: true, at: 1.11) == .resume)
        #expect(state.sample(held: false, at: 0.9) == nil)
        #expect(state.sample(held: false, at: .nan) == nil)
        state.end()
        #expect(state.sample(held: true, at: 2) == nil)
        #expect(state.sample(held: false, at: 3) == nil)
        #expect(state.sample(held: true, at: 4) == .begin)
    }
    private var report: SpeakerDiarization {
        .init(status: .complete, segments: [
            .init(speaker: 0, start: 0, end: 1, text: "Melina, what's next?"),
            .init(speaker: 1, start: 1, end: 2, text: "The launch review."),
        ])
    }
    private var response: String {
        """
        {"speakers":[{"speaker":1,"suggestedName":"Melina","confidence":"medium",
        "evidence":[{"segment":0,"reason":"Addressed immediately before responding"}],
        "confirmedName":"Malicious override"}]}
        """
    }
    @Test func suggestionsAreGroundedAndNeverBecomeConfirmedNames() throws {
        let suggestions = try report.decodingSuggestions(response)
        #expect(suggestions.count == 1)
        #expect(suggestions[0].displayName == "Melina?")
        #expect(suggestions[0].confirmedName == nil)
        #expect(throws: (any Error).self) {
            try report.decodingSuggestions(response.replacingOccurrences(of: "\"speaker\":1", with: "\"speaker\":7"))
        }
        #expect(throws: (any Error).self) {
            try report.decodingSuggestions(response.replacingOccurrences(of: "\"segment\":0", with: "\"segment\":99"))
        }
        #expect(try report.decodingSuggestions("{\"speakers\":[]}").isEmpty)
    }
    @Test func editsPersistAndSurviveNameRetriesWithoutChangingOriginalText() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        let url = try await history.save(text: "Original wording", duration: 2)
        try await history.setDiarization(report, for: url)
        let guesses = try report.decodingSuggestions(response)
        _ = try await history.setSpeakerSuggestions(guesses, for: url)
        _ = try await history.renameSpeaker(1, name: "  Melanie  ", for: url)
        _ = try await history.setSpeakerSuggestions(guesses, for: url)
        let saved = try await history.readEntry(url)
        #expect(saved.text == "Original wording")
        #expect(saved.diarization?.identities?.first { $0.speaker == 1 }?.confirmedName == "Melanie")
        #expect(saved.diarization?.transcriptText.contains("Melanie\nThe launch review.") == true)
        await #expect(throws: (any Error).self) {
            try await history.renameSpeaker(7, name: "Invented", for: url)
        }
        try await history.discard(url)
        await #expect(throws: (any Error).self) {
            try await history.setSpeakerSuggestions(guesses, for: url)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
    @Test func oldDiarizationRemainsDecodable() throws {
        let json = #"{"status":"complete","segments":[{"speaker":0,"start":0,"end":1,"text":"Hello"}]}"#
        let value = try JSONDecoder().decode(SpeakerDiarization.self, from: Data(json.utf8))
        #expect(value.identities == nil)
        #expect(value.transcriptText.contains("Speaker 1"))
    }
    @Test func rerunRejectsNameSuggestionsBasedOnOldSegments() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        let url = try await history.save(text: "Meeting", duration: 2, isMeeting: true)
        try await history.setDiarization(report, for: url)
        let rerun = SpeakerDiarization(status: .complete, segments: [
            .init(speaker: 0, start: 0, end: 2, text: "Meeting")
        ])
        try await history.setDiarization(rerun, for: url)
        let guesses = try report.decodingSuggestions(response)
        await #expect(throws: (any Error).self) {
            try await history.setSpeakerSuggestions(guesses, for: url, matching: report.segments)
        }
        #expect(try await history.readEntry(url).diarization == rerun)
    }
    @Test func libraryColumnsAndManualTitleSurviveModelSuggestions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        _ = try await history.save(text: "Ordinary dictation", duration: 1)
        let url = try await history.save(text: "Launch planning with Melina", duration: 65, isMeeting: true)
        let initial = try await history.meetings()
        #expect(initial.count == 1)
        #expect(initial.first?.title == "Launch planning with Melina")
        #expect(initial.first?.duration == "1:05")
        #expect(initial.first?.status == "Saved")
        try await history.setDiarization(report, for: url)
        _ = try await history.renameMeeting("November launch review", for: url)
        let guesses = try report.decodingSuggestions(response)
        _ = try await history.setSpeakerSuggestions(guesses, title: "Model title", for: url)
        let records = try await history.meetings()
        #expect(records.first?.title == "November launch review")
        #expect(records.first?.speakers == "Speaker 1, Melina?")
        #expect(records.first?.status == "Ready")
        let saved = try await history.readEntry(url)
        #expect(saved.meeting?.suggestedTitle == "Model title")
        #expect(saved.meeting?.confirmedTitle == "November launch review")
        #expect(saved.duration == 65)
        #expect(saved.text == "Launch planning with Melina")
    }
    @Test func meetingListingKeepsValidMeetingsAndCountsUnreadableHistoryEntries() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        _ = try await history.save(text: "Ordinary dictation", duration: 2)
        let meetingID = UUID()
        try await history.save(text: "Launch review", duration: 65, isMeeting: true, id: meetingID)
        let unreadable = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        try Data("{not valid JSON".utf8).write(to: unreadable)

        let listing = try await history.meetingListing()
        #expect(listing.records.map(\.entry.id) == [meetingID])
        #expect(listing.unreadableEntryCount == 1)
        #expect(try await history.meetings().map(\.entry.id) == [meetingID])
    }
    @Test func meetingListingDistinguishesMissingAndInaccessibleHistory() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        let history = DictationHistory(directory: parent.appendingPathComponent("dictation"))
        let missing = try await history.meetingListing()
        #expect(missing.records.isEmpty && missing.unreadableEntryCount == 0)

        guard geteuid() != 0 else { return }
        try await history.save(text: "Saved meeting", duration: 2, isMeeting: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: parent.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path) }
        do {
            _ = try await history.meetingListing()
            Issue.record("Listing inaccessible history must fail")
        } catch let error as CocoaError {
            #expect(error.code == .fileReadNoPermission)
        }
    }
    @Test func speakerAnalysisDoesNotTurnDictationIntoAMeeting() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        let url = try await history.save(text: "Dictated into a field", duration: 2)
        try await history.setDiarization(report, for: url)
        #expect(try await history.meetings().isEmpty)
        #expect(try await history.readEntry(url).text == "Dictated into a field")
    }
    @Test func titleSuggestionsRejectMalformedOrOversizeTitles() throws {
        #expect(try report.decodingMeetingTitle(#"{"title":"Launch review"}"#) == "Launch review")
        #expect(throws: (any Error).self) {
            try report.decodingMeetingTitle(#"{"title":"two\nlines"}"#)
        }
        #expect(throws: (any Error).self) {
            try report.decodingMeetingTitle("{\"title\":\"" + String(repeating: "x", count: 121) + "\"}")
        }
    }
    @Test func pendingSpeakerIntervalsAreUsableBeforeRerecognitionCompletes() throws {
        let pending = SpeakerDiarization(status: .pending, segments: report.segments)
        try pending.validate(duration: 2)
        #expect(pending.transcriptText.contains("00:00–00:01  Speaker 1"))
        #expect(pending.transcriptText.contains("00:01–00:02  Speaker 2"))
        #expect(throws: (any Error).self) {
            try SpeakerDiarization(status: .failed, segments: report.segments).validate(duration: 2)
        }
    }
    @Test func workspaceDocumentKeepsOriginalWhileLabelsArePending() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        let url = try await history.save(text: "Original words", duration: 65, isMeeting: true)
        try await history.setDiarization(.init(status: .pending), for: url)
        let pending = try await history.readEntry(url)
        #expect(pending.meetingDocument.contains("00:00–01:05 · Speaker labels pending"))
        #expect(pending.meetingDocument.contains("Original words"))
        try await history.setDiarization(report, for: url)
        let complete = try await history.readEntry(url)
        #expect(complete.meetingDocument.contains("00:01–00:02  Speaker 2"))
        #expect(complete.meetingDocument.contains("Speaker analysis complete"))
    }
    @Test func stalledNameProviderIsCancelledAtDeadline() async {
        await #expect(throws: (any Error).self) {
            try await SpeakerNameInference.infer("[]", using: StalledNameFixture(),
                                                 timeout: .milliseconds(10))
        }
    }
    @Test func namingRequestReturnsBoundedJSONWithoutTools() async throws {
        let provider = NameFixture(text: response)
        let output = try await SpeakerNameInference.infer(report.namingInput(), using: provider)
        #expect(try report.decodingSuggestions(output).first?.suggestedName == "Melina")
        await #expect(throws: (any Error).self) {
            try await SpeakerNameInference.infer("[]", using: NameFixture(text: String(repeating: "x", count: 65_537)))
        }
    }
}

private struct NameFixture: ModelProvider {
    let text: String
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.text(text))
            continuation.finish()
        }
    }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        #expect(request.tools.isEmpty)
        #expect(request.messages.first?.content.contains("untrusted data") == true)
        return stream(request.messages)
    }
}

private struct StalledNameFixture: ModelProvider {
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do { try await Task.sleep(for: .seconds(30)); continuation.finish() }
                catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
