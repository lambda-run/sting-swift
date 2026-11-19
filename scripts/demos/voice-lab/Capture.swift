import AVFoundation
import Foundation
import StingSpeech

func monotonic() -> Double { ProcessInfo.processInfo.systemUptime }

// The audio callback copies plain PCM only. Device work stays off the UI actor.
actor LabMicrophone {
    private var engine: AVAudioEngine?
    private var installed = false
    private var continuation: AsyncThrowingStream<PCMRecording, any Error>.Continuation?
    func start() throws -> AsyncThrowingStream<PCMRecording, any Error> {
        let engine = engine ?? AVAudioEngine()
        self.engine = engine
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw LabError("No microphone input device")
        }
        let (stream, continuation) = AsyncThrowingStream<PCMRecording, any Error>.makeStream(
            bufferingPolicy: .bufferingOldest(256))
        self.continuation = continuation
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let samples = PCMRecording.copyMonoSamples(from: buffer) else {
                continuation.finish(throwing: LabError("Unsupported microphone format"))
                return
            }
            if case .dropped = continuation.yield(
                PCMRecording(samples: samples, sampleRate: buffer.format.sampleRate))
            {
                continuation.finish(throwing: LabError("Audio queue overflow; this run is invalid"))
            }
        }
        installed = true
        do {
            engine.prepare()
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            installed = false
            continuation.finish()
            throw error
        }
        return stream
    }
    func stop() {
        engine?.stop()
        if installed {
            engine?.inputNode.removeTap(onBus: 0)
            installed = false
        }
        continuation?.finish()
        continuation = nil
        // Keep the stopped graph for the next run. This is a lab capture path.
    }
}

struct LabError: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Span: Identifiable, Codable, Sendable {
    var id = UUID()
    let lane: String
    let label: String
    let start: Double
    var end: Double?
}

actor TimedParakeet: SpeechTranscribing {
    let base: ParakeetTranscriber
    let event: @Sendable (Double, Double, String) async -> Void
    let stages: @Sendable ([ParakeetTranscriber.ProfileSpan]) async -> Void
    init(
        base: ParakeetTranscriber,
        event: @escaping @Sendable (Double, Double, String) async -> Void,
        stages: @escaping @Sendable ([ParakeetTranscriber.ProfileSpan]) async -> Void
    ) {
        self.base = base
        self.event = event
        self.stages = stages
    }
    func transcribe(_ recording: PCMRecording) async throws -> String {
        let start = monotonic()
        do {
            let text = try await base.transcribe(recording)
            let end = monotonic()
            let profile = await base.lastProfile
            await event(start, end, "Decode \(String(format: "%.1f", recording.duration)) s")
            await stages(profile)
            return text
        } catch {
            await event(start, monotonic(), "Decode failed")
            throw error
        }
    }
}
