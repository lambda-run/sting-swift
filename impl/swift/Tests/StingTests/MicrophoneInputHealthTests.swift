import Foundation
import Testing
import StingSpeech

private struct SlowPreview: SpeechTranscribing {
    func transcribe(_ recording: PCMRecording) async throws -> String {
        try await Task.sleep(for: .milliseconds(10))
        return "word"
    }
}

struct MicrophoneInputHealthTests {
    @Test func blockedPreviewReplaysOnlyTheUnsentAudioAfterStop() async throws {
        let writer = try AudioRecordingFile(sampleRate: 16_000)
        let (gate, unblock) = AsyncStream<Void>.makeStream()
        let (output, received) = AsyncStream<[Float]>.makeStream()
        let live = LiveTranscription(transcriber: SlowPreview()) { _ in }
        var preview = MicrophonePreview { audio in
            for await _ in gate { break }
            received.yield(audio.samples)
            do { try await live.offer(audio) } catch { Issue.record("Replay overflowed recognition") }
        }
        var expected: [Float] = []
        // 132 seconds of input with a stalled consumer and a final short packet.
        for i in 0...660 {
            let samples = [Float](repeating: Float(i) / 1024, count: i == 660 ? 37 : 3200)
            try await writer.append(samples)
            preview.offer(PCMRecording(samples: samples, sampleRate: 16_000))
            expected.append(contentsOf: samples)
        }
        let url = await writer.finish()
        defer { try? FileManager.default.removeItem(at: url) }
        unblock.finish()
        try await preview.finish(audioURL: url)
        received.finish()
        var actual: [Float] = []
        for await samples in output { actual.append(contentsOf: samples) }
        #expect(actual.count == expected.count)
        #expect(actual.elementsEqual(expected))
        #expect(try await live.finish().split(separator: " ").count == 14)
    }

    @Test func continuousInputCanOutrunSlowRecognitionBeyondTwoMinutes() async throws {
        let live = LiveTranscription(transcriber: SlowPreview()) { _ in }
        let packet = PCMRecording(samples: Array(repeating: 0.1, count: 3200), sampleRate: 16_000)
        for _ in 0..<660 { try await live.offer(packet) }
        #expect(try await live.finish().split(separator: " ").count == 14)
    }

    @Test func zeroFilledCallbacksAreSilentButNotStalled() {
        var health = MicrophoneInputHealth()
        health.record([0, 0, 0], at: 12)
        #expect(!health.isStalled(since: 10, now: 12))
        #expect(health.isSilent(since: 10, now: 12))
    }

    @Test func silenceAfterWorkingInputCanTriggerRecovery() {
        var health = MicrophoneInputHealth()
        health.record([0.1], at: 11)
        health.record([0, .nan, .infinity], at: 13)
        #expect(!health.isStalled(since: 10, now: 13))
        #expect(health.isSilent(since: 10, now: 13))
        health.record([-0.01], at: 13.1)
        #expect(!health.isSilent(since: 10, now: 13.2))
    }

    @Test func startupAndRecoveryHaveAGracePeriod() {
        let health = MicrophoneInputHealth()
        #expect(!health.isStalled(since: 20, now: 21))
        #expect(!health.isSilent(since: 20, now: 21))
        #expect(health.isStalled(since: 20, now: 22))
    }

    @Test func emptyBuffersDoNotKeepADeadInputAlive() {
        var health = MicrophoneInputHealth()
        health.record([], at: 22)
        #expect(health.isStalled(since: 20, now: 22))
    }
}
