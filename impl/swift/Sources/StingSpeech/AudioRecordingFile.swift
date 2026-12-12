import AVFoundation

/// The collector writes PCM incrementally; the UI never holds a full recording.
public actor AudioRecordingFile {
    private let url: URL
    private var file: AVAudioFile?
    private let format: AVAudioFormat

    public init(sampleRate: Double) throws {
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                channels: 1, interleaved: false)
        else { throw SpeechError.invalidAudio }
        self.format = format
        url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("caf")
        file = try AVAudioFile(forWriting: url, settings: format.settings)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func append(_ samples: [Float]) throws {
        guard let file, !samples.isEmpty else { return }
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else {
            throw SpeechError.invalidAudio
        }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
        }
        try file.write(from: buffer)
    }

    public func finish() -> URL {
        file = nil
        return url
    }
    public func discard() {
        file = nil
        try? FileManager.default.removeItem(at: url)
    }
}

/// Recording must not wait for a busy UI or recognizer. If live preview fills
/// its queue, the existing capture file holds the remaining samples in order.
package struct MicrophonePreview {
    private let queue: AsyncStream<PCMRecording>.Continuation
    private let consumer: Task<AVAudioFramePosition, Never>
    private let deliver: @Sendable (PCMRecording) async -> Void
    private let onDelay: @MainActor @Sendable () -> Void
    private var replayTail = false

    package init(onDelay: @escaping @MainActor @Sendable () -> Void = {},
                 deliver: @escaping @Sendable (PCMRecording) async -> Void) {
        self.deliver = deliver
        self.onDelay = onDelay
        let (stream, queue) = AsyncStream<PCMRecording>.makeStream(bufferingPolicy: .bufferingOldest(64))
        self.queue = queue
        consumer = Task {
            var frames: AVAudioFramePosition = 0
            for await audio in stream {
                await deliver(audio)
                frames += AVAudioFramePosition(audio.samples.count)
            }
            return frames
        }
    }

    package mutating func offer(_ audio: PCMRecording) {
        guard !replayTail else { return }
        if case .dropped = queue.yield(audio) {
            replayTail = true
            queue.finish()
            Task { @MainActor [onDelay] in onDelay() }
        }
    }

    package func finish(audioURL: URL?) async throws {
        queue.finish()
        let delivered = await withTaskCancellationHandler {
            await consumer.value
        } onCancel: { [consumer] in consumer.cancel() }
        guard replayTail, !Task.isCancelled else { return }
        guard let audioURL else { throw SpeechError.invalidAudio }
        let file = try AVAudioFile(forReading: audioURL)
        guard file.length > delivered,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_000)
        else { throw SpeechError.invalidAudio }
        file.framePosition = delivered
        while file.framePosition < file.length {
            if Task.isCancelled { return }
            try file.read(into: buffer, frameCount: buffer.frameCapacity)
            guard buffer.frameLength > 0, let samples = PCMRecording.copyMonoSamples(from: buffer)
            else { throw SpeechError.invalidAudio }
            await deliver(PCMRecording(samples: samples, sampleRate: file.processingFormat.sampleRate))
        }
    }
}
