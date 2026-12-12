import Foundation

/// One inference at a time. Finalized audio chunks are consumed once; the
/// current chunk's hypothesis is replaced, never appended to itself.
public actor LiveTranscription {
    public typealias Preview = @Sendable (String) async -> Void
    private enum Audio {
        static let rate = 16_000.0
        static let chunkFrames = 160_000
        static let finalContextFrames = 4_000
        static let maximumFinalFrames = chunkFrames + finalContextFrames
        static let maximumBacklogFrames = 1_920_000
    }
    public enum Failure: Error, LocalizedError {
        case backlog, emptyFinalTranscript
        public var errorDescription: String? {
            switch self {
            case .backlog: "Transcription could not keep up with the microphone. Please try a shorter recording."
            case .emptyFinalTranscript: "Final transcription returned no words after a successful preview."
            }
        }
    }
    private let transcriber: any SpeechTranscribing
    private let preview: Preview
    private var samples: [Float] = []
    private var segments: [String] = []
    private var latestRecognizedText = ""
    private var worker: Task<Void, Never>?
    private var revision = 0
    private var previewedRevision = -1
    private var hasRecognizedCurrentChunk = false
    private enum State {
        case accepting, finishing
        case finished(String)
        case cancelled
        case failed(any Error)
    }
    private var state: State = .accepting
    private var canProcess: Bool {
        switch state {
        case .accepting, .finishing: true
        default: false
        }
    }

    public init(transcriber: any SpeechTranscribing, preview: @escaping Preview) {
        self.transcriber = transcriber
        self.preview = preview
    }

    /// Preserve the last complete preview if capture or final inference fails.
    /// Cancellation deliberately makes those words unavailable for recovery.
    public var recoverableText: String? {
        switch state {
        case .cancelled, .finished: return nil
        case .accepting, .finishing, .failed:
            return latestRecognizedText.isEmpty ? nil : latestRecognizedText
        }
    }

    /// Pace both live previews and replay. Capture writes independently, so a
    /// slow recognizer can fall back to the recording without dropping samples.
    public func offer(_ audio: PCMRecording) async throws {
        if samples.count >= 2 * Audio.chunkFrames {
            await worker?.value
            try Task.checkCancellation()
        }
        switch state {
        case .accepting: break
        case .failed(let error): throw error
        case .finishing, .finished, .cancelled: return
        }
        let chunk: PCMRecording
        do {
            chunk = try audio.resampled(to: Audio.rate)
        } catch {
            state = .failed(error)
            throw error
        }
        guard samples.count + chunk.samples.count <= Audio.maximumBacklogFrames else {
            state = .failed(Failure.backlog)
            throw Failure.backlog
        }
        samples.append(contentsOf: chunk.samples)
        revision += 1
        startWorker()
    }

    private func startWorker() {
        guard worker == nil else { return }
        worker = Task { await drain() }
    }

    private func drain() async {
        while canProcess, !Task.isCancelled, !samples.isEmpty {
            let finishing: Bool
            if case .finishing = state { finishing = true } else { finishing = false }
            // Keep a full chunk and a short remainder eligible for the final
            // pass, where the recognizer gets right-hand context.
            let hasMoreThanFinalWindow = samples.count > Audio.maximumFinalFrames
            let commits = finishing || hasMoreThanFinalWindow
            guard commits || revision != previewedRevision else { break }
            let version = revision
            let count = hasMoreThanFinalWindow ? Audio.chunkFrames : samples.count
            var window = Array(samples.prefix(count))
            if finishing && !hasMoreThanFinalWindow {
                // This silence is inference-only and is never saved as audio.
                window += Array(repeating: 0, count: Audio.finalContextFrames)
            }
            let recording = PCMRecording(samples: window, sampleRate: Audio.rate)
            do {
                let hypothesis = try await transcriber.transcribe(recording)
                guard canProcess, !Task.isCancelled else { break }
                if commits {
                    if hypothesis.isEmpty && hasRecognizedCurrentChunk {
                        state = .failed(Failure.emptyFinalTranscript)
                        break
                    }
                    hasRecognizedCurrentChunk = false
                    samples.removeFirst(count)
                    if !hypothesis.isEmpty { segments.append(hypothesis) }
                    previewedRevision = -1
                } else {
                    hasRecognizedCurrentChunk = hasRecognizedCurrentChunk || !hypothesis.isEmpty
                    previewedRevision = version
                }
                let text = (segments + (commits || hypothesis.isEmpty ? [] : [hypothesis])).joined(
                    separator: " ")
                if !text.isEmpty {
                    latestRecognizedText = text
                    await preview(text)
                }
            } catch {
                guard canProcess, !Task.isCancelled else { break }
                if commits {
                    state = .failed(error)
                    break
                }
                previewedRevision = version
            }
        }
        worker = nil
    }

    public func finish() async throws -> String {
        switch state {
        case .finished(let text): return text
        case .cancelled: throw CancellationError()
        case .failed(let error): throw error
        case .accepting: state = .finishing
        case .finishing: break
        }
        startWorker()
        await worker?.value
        try Task.checkCancellation()
        switch state {
        case .cancelled: throw CancellationError()
        case .failed(let error): throw error
        case .finished(let text): return text
        case .accepting, .finishing:
            let text = segments.joined(separator: " ")
            state = .finished(text)
            samples.removeAll()
            return text
        }
    }

    public func cancel() async {
        state = .cancelled
        latestRecognizedText = ""
        segments.removeAll()
        worker?.cancel()
        await worker?.value
        samples.removeAll()
    }
}
