import Testing
import Foundation
import StingSpeech

struct SpeechTests {
    @Test func waveformWindowsAreIndependentOfMicrophoneCallbackSize() {
        let samples = (0..<16_000).map { Float(sin(Double($0) * 0.08) * 0.2) }
        var once = AudioEnvelope(sampleRate: 16_000), chunked = AudioEnvelope(sampleRate: 16_000)
        once.append(samples)
        for start in stride(from: 0, to: samples.count, by: 137) {
            chunked.append(Array(samples[start..<min(start + 137, samples.count)]))
        }
        #expect(once.levels == chunked.levels)
        #expect(once.levels.count == 25)
        #expect(once.levels.allSatisfy { $0 > 0 && $0 <= 1 })
    }
    @Test func silenceAndInvalidSamplesDoNotGenerateFakeMovement() {
        var envelope = AudioEnvelope(sampleRate: 16_000)
        envelope.append([Float](repeating: 0, count: 640))
        envelope.append([Float](repeating: .nan, count: 640))
        #expect(envelope.levels == [0, 0])
        envelope.append([Float](repeating: 1, count: 64_000))
        #expect(envelope.levels.count == 64)
        #expect(envelope.levels.allSatisfy { $0 == 1 })
    }
    @Test func nativeResamplerKeepsDurationAndAmplitude() throws {
        let input = PCMRecording(
            samples: (0..<48_000).map { Float(sin(Double($0) * 0.04) * 0.2) }, sampleRate: 48_000)
        let output = try input.resampled(to: 16_000)
        #expect(abs(output.duration - 1) < 0.01)
        #expect(output.samples.allSatisfy { $0.isFinite })
        #expect(output.samples.map { abs($0) }.max()! > 0.19)
    }
    @Test func missingWeightsProduceAnActionableError() async throws {
        let adapter = ParakeetTranscriber(
            directory: URL(fileURLWithPath: "/tmp/sting-no-such-models-\(UUID())"))
        do {
            _ = try await adapter.transcribe(PCMRecording(samples: [0], sampleRate: 16_000))
            Issue.record("Missing models should fail")
        } catch { #expect(error.localizedDescription.contains("Parakeet models are missing")) }
    }
    @Test func installedModelTranscribesReferenceSpeech() async throws {
        // Explicit opt-in: normal unit tests need neither a large model download nor a microphone.
        guard let models = ProcessInfo.processInfo.environment["STING_TEST_MODELS"],
            let sample = ProcessInfo.processInfo.environment["STING_TEST_AUDIO"]
        else { return }
        let adapter = ParakeetTranscriber(directory: URL(fileURLWithPath: models))
        let recording = try PCMRecording.read(URL(fileURLWithPath: sample))
        let text = try await adapter.transcribe(recording)
        #expect(text.lowercased().contains("sting keeps my workspace connected"))
        let live = LiveTranscription(transcriber: adapter) { _ in }
        let midpoint = recording.samples.count / 2
        try await live.offer(
            PCMRecording(
                samples: Array(recording.samples[..<midpoint]), sampleRate: recording.sampleRate))
        try await live.offer(
            PCMRecording(
                samples: Array(recording.samples[midpoint...]), sampleRate: recording.sampleRate))
        #expect(try await live.finish() == text)
    }
}
