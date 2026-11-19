import AppKit
import AVFoundation
import Speech
import StingSpeech
import SwiftUI
import UniformTypeIdentifiers

enum RunMode: String, CaseIterable, Identifiable {
    case both = "Side by side"
    case apple = "Apple only"
    case parakeet = "Parakeet only"
    var id: String { rawValue }
    var apple: Bool { self != .parakeet }
    var parakeet: Bool { self != .apple }
}

enum ParakeetPreset: String, CaseIterable, Identifiable {
    case baseline = "Previous · CPU/GPU · 500 ms"
    case optimized = "Optimized · ANE/CPU · 200 ms"
    var id: String { rawValue }
    var policy: ParakeetTranscriber.ComputePolicy {
        self == .baseline ? .baseline : .neuralEncoderCPUDecoder
    }
    var frames: Int { self == .baseline ? 8_000 : 3_200 }
    var batchLabel: String { self == .baseline ? "Initial 500 ms batch" : "Initial 200 ms batch" }
}

struct EngineReading {
    var text = ""
    var status = "Not loaded"
    var firstText: Double?
    var final: Double?
    var updates = 0
    var error: String?
}

@MainActor
final class LabModel: ObservableObject {
    @Published var mode: RunMode = .both
    @Published var preset: ParakeetPreset = .optimized
    @Published var phase = "idle"
    @Published var message = "Start a run, then speak. Stop to compare the final transcripts."
    @Published var apple = EngineReading()
    @Published var parakeet = EngineReading()
    @Published var spans: [Span] = []
    @Published var levels: [Float] = []
    @Published var origin = monotonic()
    @Published var firstAudio: Double?
    @Published var stopped: Double?
    @Published var ended: Double?
    @Published var warm = false
    @Published var runNumber = 0
    @Published var sourceLabel = "Microphone"
    private let microphone = LabMicrophone()
    private var model: ParakeetTranscriber
    private var modelPolicy: ParakeetTranscriber.ComputePolicy = .neuralEncoderCPUDecoder
    private var modelWarmed = false
    private var runMode: RunMode = .both
    @Published private(set) var runPreset: ParakeetPreset = .optimized
    private var live: LiveTranscription?
    private var analyzer: SpeechAnalyzer?
    private var appleInput: AsyncThrowingStream<AnalyzerInput, any Error>.Continuation?
    private var appleResults: Task<Void, Never>?
    private var appleSegments: [Double: String] = [:]
    private var appleRate = 16_000.0
    private var appleFormat: AVAudioFormat?
    private var task: Task<Void, Never>?
    private var collector: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var session = UUID()
    private let modelDirectory: URL
    private var appleUsable = false
    private var parakeetUsable = false
    var busy: Bool { phase != "idle" }

    init() {
        let path =
            ProcessInfo.processInfo.environment["STING_PARAKEET_MODELS"]
            ?? Bundle.main.object(forInfoDictionaryKey: "VoiceLabModelDirectory") as? String
            ?? FileManager.default.currentDirectoryPath + "/.models/parakeet-v3"
        modelDirectory = URL(fileURLWithPath: path)
        model = ParakeetTranscriber(
            directory: modelDirectory, computePolicy: modelPolicy, profiling: true)
    }
    func span(_ lane: String, _ label: String, _ start: Double, _ end: Double? = nil) {
        spans.append(
            Span(lane: lane, label: label, start: start - origin, end: end.map { $0 - origin }))
    }
    func close(_ label: String, at time: Double = monotonic()) {
        if let index = spans.lastIndex(where: { $0.label == label && $0.end == nil }) {
            spans[index].end = time - origin
        }
    }
    func mark(_ lane: String, _ label: String, at time: Double = monotonic()) {
        span(lane, label, time, time)
    }

    private func prepareApple(install: Bool, token: UUID) async throws {
        let began = monotonic()
        span("Apple setup", "Prepare Apple", began)
        defer { close("Prepare Apple") }
        guard SpeechTranscriber.isAvailable,
            let locale = await SpeechTranscriber.supportedLocale(
                equivalentTo: Locale(identifier: "en-US"))
        else {
            throw LabError("Apple SpeechTranscriber is unavailable for English (US) on this Mac")
        }
        let transcriber = SpeechTranscriber(
            locale: locale, preset: .timeIndexedProgressiveTranscription)
        let status = await AssetInventory.status(forModules: [transcriber])
        if status != .installed {
            guard install else {
                throw LabError(
                    "Apple language assets need installation. Click Prepare / warm engines first.")
            }
            message = "Installing Apple's English speech assets…"
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [
                transcriber
            ]) {
                try await request.downloadAndInstall()
            }
        }
        try Task.checkCancellation()
        guard token == session else { throw CancellationError() }
        guard
            let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]
            )
        else { throw LabError("No Apple-compatible audio format") }
        guard format.channelCount == 1 else {
            throw LabError("Apple requires a non-mono audio format")
        }
        appleFormat = format
        appleRate = format.sampleRate
        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        self.analyzer = analyzer
        try await analyzer.prepareToAnalyze(in: format)
        guard token == session else {
            await analyzer.cancelAndFinishNow()
            throw CancellationError()
        }
        let (stream, continuation) = AsyncThrowingStream<AnalyzerInput, any Error>.makeStream(
            bufferingPolicy: .bufferingOldest(512))
        appleInput = continuation
        appleResults = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self, token == self.session, !Task.isCancelled else { return }
                    let now = monotonic()
                    let start = result.range.start.seconds
                    let text = String(result.text.characters)
                    // Each progressive result replaces the suffix covering its audio range.
                    self.appleSegments = self.appleSegments.filter { $0.key < start }
                    self.appleSegments[start] = text
                    let assembled = self.appleSegments.sorted { $0.key < $1.key }.map(\.value)
                        .joined(separator: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !assembled.isEmpty, assembled != self.apple.text {
                        self.apple.text = assembled
                        self.apple.updates += 1
                        if self.apple.firstText == nil {
                            self.apple.firstText = now
                            self.mark("Apple text", "First text", at: now)
                        } else {
                            self.mark(
                                "Apple text", result.isFinal ? "Stable text" : "Partial update",
                                at: now)
                        }
                    }
                }
            } catch {
                guard let self, token == self.session, !Task.isCancelled else { return }
                self.apple.error = error.localizedDescription
                self.apple.status = "Failed"
            }
        }
        try await analyzer.start(inputSequence: stream)
        apple.status = "Ready · streaming"
        appleUsable = true
    }

    private func prepareParakeet(warmup: Bool, token: UUID) async throws {
        if modelPolicy != preset.policy {
            modelPolicy = preset.policy
            warm = false
            modelWarmed = false
            model = ParakeetTranscriber(
                directory: modelDirectory, computePolicy: modelPolicy, profiling: true)
        }
        parakeet.status = warmup ? "Loading + warming model…" : "Loading model…"
        let began = monotonic()
        span("Parakeet setup", warmup ? "Load + warm Parakeet" : "Load Parakeet", began)
        defer { close(warmup ? "Load + warm Parakeet" : "Load Parakeet") }
        if warmup { try await model.warmUp() } else { try await model.prepare() }
        guard token == session else { throw CancellationError() }
        if warmup { modelWarmed = true }
        parakeet.status = modelWarmed ? "Ready · warmed" : "Ready · first prediction may compile"
        parakeetUsable = true
        let timed = TimedParakeet(base: model) { [weak self] start, end, label in
            await self?.decodeEvent(start, end, label, token: token)
        } stages: { [weak self] profile in
            await self?.stageEvents(profile, token: token)
        }
        live = LiveTranscription(transcriber: timed) { [weak self] text in
            await self?.parakeetPreview(text, token: token)
        }
    }
    private func decodeEvent(_ start: Double, _ end: Double, _ label: String, token: UUID) {
        guard token == session else { return }
        close(runPreset.batchLabel, at: start)
        modelWarmed = true
        span("Parakeet inference", label, start, end)
    }
    private func stageEvents(_ profile: [ParakeetTranscriber.ProfileSpan], token: UUID) {
        guard token == session else { return }
        for stage in profile {
            span("Parakeet " + stage.stage.lowercased(), stage.stage, stage.start, stage.end)
        }
    }
    private func parakeetPreview(_ text: String, token: UUID) {
        guard token == session, text != parakeet.text else { return }
        let now = monotonic()
        parakeet.text = text
        parakeet.updates += 1
        if parakeet.firstText == nil {
            parakeet.firstText = now
            mark("Parakeet text", "First text", at: now)
        } else {
            mark("Parakeet text", "Partial update", at: now)
        }
    }

    func prepare() {
        guard !busy else { return }
        resetRun()
        phase = "preparing"
        message = "Preparing models. This does not start the microphone."
        let token = session
        task = Task {
            async let a: Void = setupApple(install: true, token: token)
            async let p: Void = setupParakeet(warmup: true, token: token)
            _ = await (a, p)
            guard token == session else { return }
            appleInput?.finish()
            await analyzer?.cancelAndFinishNow()
            appleResults?.cancel()
            await live?.cancel()
            live = nil
            warm = parakeetUsable && appleUsable
            phase = "idle"
            ended = monotonic()
            message =
                (!mode.apple || appleUsable) && (!mode.parakeet || parakeetUsable)
                ? "Both selected engines are ready. Start recording when you're ready to speak."
                : "Preparation failed for a selected engine. See its error below."
        }
    }
    private func setupApple(install: Bool, token: UUID) async {
        guard mode.apple else {
            apple.status = "Disabled"
            return
        }
        do { try await prepareApple(install: install, token: token) } catch {
            if token == session {
                apple.error = error.localizedDescription
                apple.status = "Unavailable"
            }
        }
    }
    private func setupParakeet(warmup: Bool, token: UUID) async {
        guard mode.parakeet else {
            parakeet.status = "Disabled"
            return
        }
        do { try await prepareParakeet(warmup: warmup, token: token) } catch {
            if token == session {
                parakeet.error = error.localizedDescription
                parakeet.status = "Unavailable"
            }
        }
    }
    private func resetRun() {
        session = UUID()
        origin = monotonic()
        ended = nil
        firstAudio = nil
        stopped = nil
        runMode = mode
        runPreset = preset
        apple = EngineReading()
        parakeet = EngineReading()
        appleSegments = [:]
        levels = []
        spans = []
        appleUsable = false
        parakeetUsable = false
    }

    func start(replay: URL? = nil) {
        guard !busy else { return }
        resetRun()
        runNumber += 1
        phase = "preparing"
        sourceLabel = replay == nil ? "Microphone" : "Real-time file replay"
        message =
            replay == nil
            ? "Preparing the selected engines…"
            : "Preparing engines for the reference audio replay…"
        let token = session
        task = Task {
            async let a: Void = setupApple(install: true, token: token)
            async let p: Void = setupParakeet(warmup: false, token: token)
            _ = await (a, p)
            guard token == session else { return }
            guard appleUsable || parakeetUsable else {
                complete("Neither engine is ready. See the engine cards.")
                return
            }
            // A comparison is valid only when all selected engines are ready.
            // Never silently turn a side-by-side run into a single-engine run.
            guard (!mode.apple || appleUsable) && (!mode.parakeet || parakeetUsable) else {
                appleInput?.finish()
                await analyzer?.cancelAndFinishNow()
                appleResults?.cancel()
                await live?.cancel()
                complete(
                    "A selected engine could not start. Resolve its error, or choose a solo run.")
                return
            }
            do {
                let stream: AsyncThrowingStream<PCMRecording, any Error>
                if let replay {
                    let recording = try await Task.detached {
                        try PCMRecording.read(replay).resampled(to: 16_000)
                    }.value
                    guard recording.duration <= 120 else {
                        throw LabError("Replay files are limited to 120 seconds")
                    }
                    stream = replayStream(recording)
                } else {
                    let permissionStart = monotonic()
                    guard await AVCaptureDevice.requestAccess(for: .audio) else {
                        throw LabError(
                            "Microphone access denied. Enable Voice Lab in System Settings → Privacy & Security → Microphone."
                        )
                    }
                    span("Capture", "Permission check", permissionStart, monotonic())
                    let start = monotonic()
                    span("Capture", "Microphone startup", start)
                    stream = try await microphone.start()
                }
                guard token == session else {
                    await microphone.stop()
                    return
                }
                phase = "recording"
                message =
                    replay != nil
                    ? "Replaying the audio file in real time. No microphone is in use."
                    : (mode == .both
                        ? "Speak now. Both engines receive the same audio."
                        : "Speak now. Recording for \(mode.rawValue).")
                collector = Task { await collect(stream, token: token) }
                watchdog = Task {
                    try? await Task.sleep(for: .seconds(3))
                    guard token == session, !Task.isCancelled, phase == "recording",
                        firstAudio == nil
                    else { return }
                    message = "No microphone buffers received. Check the selected input device."
                    stop()
                }
            } catch {
                appleInput?.finish()
                await analyzer?.cancelAndFinishNow()
                appleResults?.cancel()
                await live?.cancel()
                if token == session { complete(error.localizedDescription) }
            }
        }
    }

    private func replayStream(_ recording: PCMRecording) -> AsyncThrowingStream<
        PCMRecording, any Error
    > {
        AsyncThrowingStream { continuation in
            let feeder = Task {
                let clock = ContinuousClock()
                let start = clock.now
                do {
                    for offset in stride(from: 0, to: recording.samples.count, by: 320) {
                        try await clock.sleep(
                            until: start.advanced(by: .seconds(Double(offset) / 16_000)))
                        try Task.checkCancellation()
                        continuation.yield(
                            PCMRecording(
                                samples: Array(
                                    recording.samples[
                                        offset..<min(offset + 320, recording.samples.count)]),
                                sampleRate: 16_000))
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in feeder.cancel() }
        }
    }

    private func collect(_ stream: AsyncThrowingStream<PCMRecording, any Error>, token: UUID) async
    {
        let resampler = PCMStreamResampler(outputRate: 16_000)
        let appleResampler = PCMStreamResampler(outputRate: appleRate)
        var pending: [Float] = []
        var frames = 0
        var envelope = AudioEnvelope(sampleRate: 16_000)
        var nextWaveformFrame = 640
        do {
            for try await packet in stream {
                guard token == session, !Task.isCancelled else { return }
                if stopped != nil { break }
                if firstAudio == nil {
                    let now = monotonic()
                    firstAudio = now
                    close("Microphone startup", at: now)
                    span("Capture", "Audio capture", now)
                    if appleUsable { span("Apple streaming", "Streaming session", now) }
                    if parakeetUsable { span("Parakeet batching", runPreset.batchLabel, now) }
                }
                let samples = try resampler.append(packet)
                frames += samples.count
                envelope.append(samples)
                // UI updates at envelope cadence, not at every device packet.
                if frames >= nextWaveformFrame {
                    levels = envelope.levels
                    nextWaveformFrame = frames + 640
                }
                if appleUsable { try feedApple(try appleResampler.append(packet)) }
                pending.append(contentsOf: samples)
                if pending.count >= runPreset.frames {
                    if parakeetUsable {
                        try await live?.offer(PCMRecording(samples: pending, sampleRate: 16_000))
                    }
                    pending.removeAll(keepingCapacity: true)
                }
                if frames >= 120 * 16_000 {
                    message = "Reached the lab's 120-second run limit."
                    break
                }
            }
            let tail = try resampler.finish()
            pending.append(contentsOf: tail)
            if appleUsable { try feedApple(try appleResampler.finish()) }
            if parakeetUsable, !pending.isEmpty {
                try await live?.offer(PCMRecording(samples: pending, sampleRate: 16_000))
            }
            guard token == session, !Task.isCancelled else { return }
            if stopped == nil {
                stopped = monotonic()
                mark("Capture", "Stop requested")
            }
            close("Audio capture")
            close(runPreset.batchLabel)
            phase = "finishing"
            await microphone.stop()
            watchdog?.cancel()
            appleInput?.finish()
            async let a: Void = finishApple(token: token)
            async let p: Void = finishParakeet(token: token)
            _ = await (a, p)
            guard token == session else { return }
            complete(
                firstAudio == nil
                    ? "No audio was captured."
                    : "Run complete. Timings are observed wall-clock values, not estimates.")
        } catch {
            guard token == session else { return }
            await microphone.stop()
            appleInput?.finish(throwing: error)
            await analyzer?.cancelAndFinishNow()
            appleResults?.cancel()
            await live?.cancel()
            complete("Run invalid: " + error.localizedDescription)
        }
    }
    private func feedApple(_ samples: [Float]) throws {
        guard !samples.isEmpty else { return }
        guard let format = appleFormat else { throw SpeechError.invalidAudio }
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else { throw SpeechError.invalidAudio }
        buffer.frameLength = buffer.frameCapacity
        // SpeechAnalyzer commonly requests int16 PCM. Supply its negotiated
        // format instead of assuming the float32 format used by Parakeet.
        let buffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        guard let data = buffers.first?.mData else { throw SpeechError.invalidAudio }
        switch format.commonFormat {
        case .pcmFormatFloat32:
            samples.withUnsafeBufferPointer {
                data.assumingMemoryBound(to: Float.self).update(
                    from: $0.baseAddress!, count: samples.count)
            }
        case .pcmFormatInt16:
            let target = data.assumingMemoryBound(to: Int16.self)
            for index in samples.indices {
                target[index] = Int16(
                    clamping: Int((max(-1, min(1, samples[index])) * 32767).rounded()))
            }
        case .pcmFormatInt32:
            let target = data.assumingMemoryBound(to: Int32.self)
            for index in samples.indices {
                target[index] = Int32(
                    clamping: Int64(
                        (Double(max(-1, min(1, samples[index]))) * 2147483647).rounded()))
            }
        case .pcmFormatFloat64:
            let target = data.assumingMemoryBound(to: Double.self)
            for index in samples.indices { target[index] = Double(samples[index]) }
        default: throw LabError("Unsupported Apple PCM format")
        }
        if case .dropped = appleInput?.yield(AnalyzerInput(buffer: buffer)) {
            throw LabError("Apple audio queue overflow; this run is invalid")
        }
    }
    private func finishApple(token: UUID) async {
        guard appleUsable else { return }
        span("Apple finalize", "Finalize Apple", monotonic())
        apple.status = "Finalizing…"
        do {
            try await analyzer?.finalizeAndFinishThroughEndOfInput()
            await appleResults?.value
            guard token == session else { return }
            if apple.error == nil {
                apple.final = monotonic()
                apple.status = apple.text.isEmpty ? "Finished · no words" : "Final"
                mark("Apple text", "Final ready", at: apple.final!)
            } else {
                apple.status = "Failed"
            }
        } catch {
            if token == session {
                apple.error = error.localizedDescription
                apple.status = "Failed"
            }
        }
        if token == session {
            close("Finalize Apple")
            close("Streaming session")
        }
    }
    private func finishParakeet(token: UUID) async {
        guard parakeetUsable else { return }
        span("Parakeet finalize", "Finalize Parakeet", monotonic())
        parakeet.status = "Finalizing…"
        do {
            let text = try await live?.finish() ?? ""
            guard token == session else { return }
            parakeet.text = text
            parakeet.final = monotonic()
            parakeet.status = text.isEmpty ? "Finished · no words" : "Final"
            mark("Parakeet text", "Final ready", at: parakeet.final!)
        } catch {
            if token == session {
                parakeet.error = error.localizedDescription
                parakeet.status = "Failed"
            }
        }
        if token == session { close("Finalize Parakeet") }
    }
    func stop() {
        guard phase == "recording" else { return }
        stopped = monotonic()
        mark("Capture", "Stop requested")
        phase = "finishing"
        Task { await microphone.stop() }
        // File replay has its own stream; cancellation of its collector is handled by Cancel.
    }
    func cancel() {
        guard busy else { return }
        session = UUID()
        phase = "cancelling"
        task?.cancel()
        collector?.cancel()
        watchdog?.cancel()
        appleInput?.finish()
        appleResults?.cancel()
        Task {
            await microphone.stop()
            await analyzer?.cancelAndFinishNow()
            await live?.cancel()
            complete("Cancelled. No text was inserted or saved.")
        }
    }
    private func complete(_ text: String) {
        let now = monotonic()
        for index in spans.indices where spans[index].end == nil { spans[index].end = now - origin }
        ended = now
        phase = "idle"
        message = text
        watchdog?.cancel()
    }
    func replayFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { start(replay: url) }
    }
    func export(to url: URL? = nil) {
        var destination = url
        if destination == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "voice-lab-run-\(runNumber).json"
            guard panel.runModal() == .OK else { return }
            destination = panel.url
        }
        guard let destination else { return }
        let object: [String: Any] = [
            "mode": runMode.rawValue, "parakeetPreset": runPreset.rawValue,
            "computePolicy": runPreset.policy.rawValue,
            "outcome": message, "phase": phase,
            "source": sourceLabel, "run": runNumber, "warmedExplicitly": warm,
            "metricDefinition":
                "First text measured from first captured audio, including any silence; not word emission latency. Both mode includes resource contention. Setup timings include engine preparation, not OS cold boot.",
            "firstAudioMs": firstAudio.map { ($0 - origin) * 1000 } as Any? ?? NSNull(),
            "stopMs": stopped.map { ($0 - origin) * 1000 } as Any? ?? NSNull(),
            "apple": reading(apple), "parakeet": reading(parakeet),
            "events": spans.map {
                [
                    "lane": $0.lane, "label": $0.label, "startMs": $0.start * 1000,
                    "endMs": ($0.end ?? $0.start) * 1000,
                ] as [String: Any]
            },
        ]
        do {
            try JSONSerialization.data(
                withJSONObject: object, options: [.prettyPrinted, .sortedKeys]
            ).write(to: destination, options: .atomic)
        } catch { message = "Export failed: " + error.localizedDescription }
    }
    private func reading(_ value: EngineReading) -> [String: Any] {
        [
            "text": value.text, "status": value.status, "error": value.error as Any? ?? NSNull(),
            "updates": value.updates,
            "firstTextFromAudioMs": value.firstText.flatMap { text in
                firstAudio.map { (text - $0) * 1000 }
            } as Any? ?? NSNull(),
            "finalAfterStopMs": value.final.flatMap { final in stopped.map { (final - $0) * 1000 } }
                as Any? ?? NSNull(),
        ]
    }
}
