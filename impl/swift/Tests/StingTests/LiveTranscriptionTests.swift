import AudioToolbox
import Foundation
import Testing
import StingSpeech

private actor ScriptedSpeech: SpeechTranscribing {
    private var replies: [String]
    private(set) var durations: [Double] = []
    init(_ replies: [String]) { self.replies = replies }
    func transcribe(_ recording: PCMRecording) async throws -> String {
        durations.append(recording.duration)
        return replies.removeFirst()
    }
}

private struct SuspendedSpeech: SpeechTranscribing {
    let started: AsyncStream<Void>.Continuation
    func transcribe(_ recording: PCMRecording) async throws -> String {
        started.yield(())
        try await Task.sleep(for: .seconds(30))
        return "This must not appear after cancellation"
    }
}

private enum RecognitionFailure: Error {
    case prediction
}

private actor PreviewThenFailure: SpeechTranscribing {
    private var calls = 0
    func transcribe(_ recording: PCMRecording) async throws -> String {
        calls += 1
        if calls == 1 { return "Keep these words." }
        throw RecognitionFailure.prediction
    }
}

private struct TailContextSpeech: SpeechTranscribing {
    func transcribe(_ recording: PCMRecording) async throws -> String {
        recording.samples.suffix(4_000).allSatisfy { $0 == 0 }
            ? "Keep the last word." : "Keep the last"
    }
}

struct LiveTranscriptionTests {
    private func audio(seconds: Int) -> PCMRecording {
        PCMRecording(samples: Array(repeating: 0.1, count: seconds * 16_000), sampleRate: 16_000)
    }

    @Test func finalPassIncludesContextAfterTheLastSpokenSample() async throws {
        let session = LiveTranscription(transcriber: TailContextSpeech()) { _ in }
        try await session.offer(audio(seconds: 1))
        #expect(try await session.finish() == "Keep the last word.")
    }

    @Test(arguments: [160_000, 160_001, 164_000])
    func finalPassKeepsContextAtAndJustAfterAFullChunk(frames: Int) async throws {
        let (previews, continuation) = AsyncStream<String>.makeStream()
        let session = LiveTranscription(transcriber: TailContextSpeech()) { continuation.yield($0) }
        let recording = PCMRecording(
            samples: Array(repeating: 0.1, count: frames), sampleRate: 16_000)
        try await session.offer(recording)
        var preview = previews.makeAsyncIterator()
        #expect(await preview.next() == "Keep the last")
        #expect(try await session.finish() == "Keep the last word.")
    }

    @Test func partialHypothesesReplaceRatherThanAppend() async throws {
        let speech = ScriptedSpeech(["Hello", "Hello world", "Hello world."])
        let (previews, continuation) = AsyncStream<String>.makeStream()
        let session = LiveTranscription(transcriber: speech) { continuation.yield($0) }
        var preview = previews.makeAsyncIterator()
        try await session.offer(audio(seconds: 1))
        #expect(await preview.next() == "Hello")
        try await session.offer(audio(seconds: 1))
        #expect(await preview.next() == "Hello world")
        #expect(try await session.finish() == "Hello world.")
        // Finalization is idempotent and late capture callbacks cannot append.
        try await session.offer(audio(seconds: 1))
        #expect(try await session.finish() == "Hello world.")
        #expect(await speech.durations == [1, 2, 2.25])
        #expect(await session.recoverableText == nil)
    }

    @Test func emptyFinalPassPreservesTheRecognizedPreview() async throws {
        let (previews, continuation) = AsyncStream<String>.makeStream()
        let session = LiveTranscription(transcriber: ScriptedSpeech(["Already heard.", ""])) {
            continuation.yield($0)
        }
        try await session.offer(audio(seconds: 1))
        var preview = previews.makeAsyncIterator()
        #expect(await preview.next() == "Already heard.")
        await #expect(throws: LiveTranscription.Failure.self) { try await session.finish() }
        #expect(await session.recoverableText == "Already heard.")
    }

    @Test func finalInferenceFailurePreservesRecognizedWordsForADraft() async throws {
        let (previews, continuation) = AsyncStream<String>.makeStream()
        let session = LiveTranscription(transcriber: PreviewThenFailure()) {
            continuation.yield($0)
        }
        var preview = previews.makeAsyncIterator()
        try await session.offer(audio(seconds: 1))
        #expect(await preview.next() == "Keep these words.")
        do {
            _ = try await session.finish()
            Issue.record("Failed final inference reported success")
        } catch { #expect(error is RecognitionFailure) }
        #expect(await session.recoverableText == "Keep these words.")
        // Later capture callbacks surface the failure so recording can stop,
        // without appending to or replacing the recovered words.
        do {
            try await session.offer(audio(seconds: 1))
            Issue.record("Failed input was silently accepted")
        } catch { #expect(error is RecognitionFailure) }
        #expect(await session.recoverableText == "Keep these words.")
        await session.cancel()
        #expect(await session.recoverableText == nil)
    }

    @Test func invalidInputCannotTurnEarlierWordsIntoASuccessfulFinalTranscript() async throws {
        let (previews, continuation) = AsyncStream<String>.makeStream()
        let session = LiveTranscription(transcriber: ScriptedSpeech(["Keep this preview."])) {
            continuation.yield($0)
        }
        var preview = previews.makeAsyncIterator()
        try await session.offer(audio(seconds: 1))
        #expect(await preview.next() == "Keep this preview.")
        do {
            try await session.offer(PCMRecording(samples: [0.1], sampleRate: 0))
            Issue.record("Invalid input was accepted")
        } catch SpeechError.invalidAudio {} catch {
            Issue.record("Unexpected input failure: \(error)")
        }
        #expect(await session.recoverableText == "Keep this preview.")
        do {
            _ = try await session.finish()
            Issue.record("Dropped input reported a successful final transcript")
        } catch SpeechError.invalidAudio {} catch {
            Issue.record("Unexpected finalization failure: \(error)")
        }
    }

    @Test func backlogFailureKeepsTheLastPreviewWithoutClaimingAFinalTranscript() async throws {
        let (previews, continuation) = AsyncStream<String>.makeStream()
        let session = LiveTranscription(transcriber: ScriptedSpeech(["Already recognized."])) {
            continuation.yield($0)
        }
        var preview = previews.makeAsyncIterator()
        try await session.offer(audio(seconds: 1))
        #expect(await preview.next() == "Already recognized.")
        do {
            try await session.offer(audio(seconds: 121))
            Issue.record("Backlog was silently dropped")
        } catch { #expect(error is LiveTranscription.Failure) }
        #expect(await session.recoverableText == "Already recognized.")
        do {
            _ = try await session.finish()
            Issue.record("Incomplete session finalized")
        } catch { #expect(error is LiveTranscription.Failure) }
    }

    @Test func longRecordingConsumesEveryChunkOnceWithoutSessionDeadline() async throws {
        let speech = ScriptedSpeech(["First", "second", "third", "last."])
        let session = LiveTranscription(transcriber: speech) { _ in }
        try await session.offer(audio(seconds: 35))
        #expect(try await session.finish() == "First second third last.")
        #expect(await speech.durations == [10, 10, 10, 5.25])
    }

    @Test func cancellationStopsInferenceAndPreventsFinalInsertion() async throws {
        let (starts, continuation) = AsyncStream<Void>.makeStream()
        let session = LiveTranscription(transcriber: SuspendedSpeech(started: continuation)) { _ in
            Issue.record("Cancelled inference must not publish a hypothesis")
        }
        var started = starts.makeAsyncIterator()
        try await session.offer(audio(seconds: 1))
        await started.next()
        await session.cancel()
        do {
            _ = try await session.finish()
            Issue.record("Cancelled session finalized")
        } catch { #expect(error is CancellationError) }
        #expect(await session.recoverableText == nil)
    }

    @Test func backlogFailureIsExplicitInsteadOfSilentlyTruncating() async throws {
        let session = LiveTranscription(transcriber: ScriptedSpeech([])) { _ in }
        do {
            try await session.offer(audio(seconds: 121))
            Issue.record("Unbounded audio backlog")
        } catch { #expect(error is LiveTranscription.Failure) }
        #expect(await session.recoverableText == nil)
        do {
            _ = try await session.finish()
            Issue.record("Failed session finalized")
        } catch { #expect(error is LiveTranscription.Failure) }
    }

    @Test func historyWritesPortablePrivateTranscriptWithoutAudio() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = DictationHistory(directory: directory)
        let file = try await history.save(text: "Hello world.", duration: 35)
        let data = try Data(contentsOf: file)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(DictationHistory.Entry.self, from: data)
        #expect(entry.version == 1 && entry.text == "Hello world." && entry.duration == 35)
        #expect(file.pathExtension == "json")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 1)
        let permissions =
            try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]
            as? NSNumber
        #expect(permissions?.intValue == 0o600)
    }

    @Test func companionAudioSurvivesCaptureFileRemoval() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = try AudioRecordingFile(sampleRate: 16_000)
        try await writer.append(
            (0..<16_000).map { Float(sin(Double($0) * 2 * .pi * 440 / 16_000)) * 0.2 })
        let temporary = await writer.finish()
        let original = try Data(contentsOf: temporary)
        let file = try await DictationHistory(directory: directory).save(
            text: "A recording", duration: 1, audioURL: temporary)
        try FileManager.default.removeItem(at: temporary)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(DictationHistory.Entry.self, from: Data(contentsOf: file))
        let audio = directory.appendingPathComponent(try #require(entry.audioFile))
        let recording = try PCMRecording.read(audio)
        var bytes: UInt32 = 0
        let property = kAudioFormatProperty_EncodeFormatIDs
        try #require(AudioFormatGetPropertyInfo(property, 0, nil, &bytes) == noErr)
        var formats = [AudioFormatID](repeating: 0, count: Int(bytes) / MemoryLayout<AudioFormatID>.size)
        try #require(AudioFormatGetProperty(property, 0, nil, &bytes, &formats) == noErr)
        if formats.contains(kAudioFormatMPEG4AAC) {
            #expect(audio.pathExtension == "m4a")
        } else {
            #expect(audio.pathExtension == temporary.pathExtension)
            #expect(try Data(contentsOf: audio) == original)
        }
        #expect(abs(recording.duration - 1) < 0.15)
        #expect(recording.samples.contains { abs($0) > 0.1 })
        let permissions =
            try FileManager.default.attributesOfItem(atPath: audio.path)[.posixPermissions]
            as? NSNumber
        #expect(permissions?.intValue == 0o600)
    }

    @Test func externalInsertionDropsAudioAndCancellationRemovesTheHistoryPair() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = try AudioRecordingFile(sampleRate: 16_000)
        try await writer.append([Float](repeating: 0.2, count: 1_600))
        let temporary = await writer.finish()
        defer { try? FileManager.default.removeItem(at: temporary) }
        let history = DictationHistory(directory: directory)
        let external = try await history.save(
            text: "External field", duration: 0.1, audioURL: temporary)
        try await history.discardAudio(external)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(
            DictationHistory.Entry.self, from: Data(contentsOf: external))
        #expect(entry.text == "External field" && entry.audioFile == nil)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: directory.path) == [
                external.lastPathComponent
            ])
        let cancelled = try await history.save(
            text: "Cancelled delivery", duration: 0.1, audioURL: temporary)
        try await history.discard(cancelled)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: directory.path) == [
                external.lastPathComponent
            ])
    }

}
