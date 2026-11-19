import StingAppKit
import AVFoundation
import AppKit
import CoreAudio
import AudioToolbox
import OSLog
import StingSpeech
import StingAudioBridge

/// The callback copies PCM once into an ordered stream. No UI, files or inference on the audio thread.
@MainActor
final class MicrophoneCapture {
    private enum Timing {
        static let envelopeSeconds = 0.04
        static let previewSeconds = 0.2
        static let healthSeconds = 1.0
        static let maximumQueuedBuffers = 256
    }
    enum Authorization { case notRequested, authorized, denied, restricted }
    var authorization: Authorization {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined: .notRequested
        case .authorized: .authorized
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .restricted
        }
    }
    private let input = MicrophoneInput()
    fileprivate enum Packet: Sendable {
        case samples(PCMRecording)
        case unsupported
    }
    private var continuation: AsyncThrowingStream<Packet, any Error>.Continuation?
    private var collector: Task<AudioCaptureResult, Never>?
    private var generation = 0
    private var permissionRequest: Task<Bool, Never>?
    private var pendingStop: Task<Void, Never>?

    func requestPermission() async -> Bool {
        switch authorization {
        case .authorized: return true
        case .denied, .restricted: return false
        case .notRequested: break
        }
        if let permissionRequest { return await permissionRequest.value }
        // Keep the system request alive even when the user releases the hold chord.
        let request = Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            return await AVCaptureDevice.requestAccess(for: .audio)
        }
        permissionRequest = request
        let allowed = await request.value
        permissionRequest = nil
        return allowed
    }

    /// Builds the input graph off the UI actor without starting the microphone.
    func prepare(deviceUID: String = "") async throws {
        guard authorization == .authorized else { return }
        await pendingStop?.value
        try Task.checkCancellation()
        await input.configure(deviceUID: deviceUID)
        _ = try await input.prepare()
    }

    func start(
        deviceUID: String = "", levels: @escaping @MainActor @Sendable ([Float]) -> Void,
        snapshot: @escaping @Sendable (PCMRecording) async -> Void
    ) async throws {
        generation += 1
        let session = generation
        let allowed = await requestPermission()
        guard session == generation, !Task.isCancelled else { throw CancellationError() }
        guard allowed else { throw CaptureError.permission }
        await pendingStop?.value
        guard session == generation, !Task.isCancelled else { throw CancellationError() }
        await input.configure(deviceUID: deviceUID)
        guard session == generation, !Task.isCancelled else { throw CancellationError() }
        let (stream, continuation) = AsyncThrowingStream<Packet, any Error>.makeStream(
            bufferingPolicy: .bufferingOldest(Timing.maximumQueuedBuffers))
        self.continuation = continuation
        let began = ProcessInfo.processInfo.systemUptime
        collector = Task.detached {
            let rate = 16_000.0
            let resampler = PCMStreamResampler(outputRate: rate)
            let writer = try? AudioRecordingFile(sampleRate: rate)
            var audioFailed = false
            var healthSamples: [Float] = [], pendingAudio: [Float] = [],
                envelope = AudioEnvelope(sampleRate: rate)
            var buffers = 0, unsupported = 0, pendingFrames = 0, overflowed = false
            let healthLimit = Int(rate * Timing.healthSeconds)
            do {
                for try await chunk in stream {
                    guard !Task.isCancelled else { break }
                    guard case .samples(let recording) = chunk else {
                        unsupported += 1
                        continue
                    }
                    let samples = try resampler.append(recording)
                    buffers += 1
                    do { try await writer?.append(samples) } catch { audioFailed = true }
                    // Keep a bounded health sample, including speech after silence.
                    if healthSamples.count < healthLimit
                        || samples.contains(where: { abs($0) > 0.00001 })
                    {
                        healthSamples = Array((healthSamples + samples).suffix(healthLimit))
                    }
                    pendingAudio.append(contentsOf: samples)
                    envelope.append(samples)
                    pendingFrames += samples.count
                    if pendingFrames >= Int(rate * Timing.envelopeSeconds) {
                        pendingFrames = 0
                        await levels(envelope.levels)
                    }
                    if pendingAudio.count >= Int(rate * Timing.previewSeconds) {
                        await snapshot(PCMRecording(samples: pendingAudio, sampleRate: rate))
                        pendingAudio.removeAll(keepingCapacity: true)
                    }
                }
            } catch { overflowed = true }
            do {
                let tail = try resampler.finish()
                pendingAudio.append(contentsOf: tail)
                try await writer?.append(tail)
            } catch { audioFailed = true }
            if !pendingAudio.isEmpty {
                await snapshot(PCMRecording(samples: pendingAudio, sampleRate: rate))
            }
            let audioURL: URL?
            if audioFailed || overflowed {
                await writer?.discard()
                audioURL = nil
            } else {
                audioURL = await writer?.finish()
            }
            return AudioCaptureResult(
                recording: PCMRecording(samples: healthSamples, sampleRate: rate),
                elapsed: ProcessInfo.processInfo.systemUptime - began, receivedBuffers: buffers,
                unsupportedBuffers: unsupported, overflowed: overflowed, audioURL: audioURL)
        }
        do { try await input.start(continuation) } catch {
            if session == generation { _ = await stop(discard: true) }
            throw error
        }

    }
    /// Rebuild a stopped/stalled graph without closing this recording's stream.
    func checkInput() async throws { try await input.checkInput() }
    var inputName: String? { get async { await input.displayName } }
    /// Invalidate delivery synchronously, then serialize teardown with the
    /// next start on this same device. Retrying must not create another native
    /// session while macOS is still inside an earlier start call.
    func discard() {
        generation += 1
        continuation?.finish()
        continuation = nil
        let current = collector
        collector = nil
        let previous = pendingStop
        pendingStop = Task { [input] in
            await previous?.value
            await input.stop()
            if let result = await current?.value, let url = result.audioURL {
                await Task.detached { try? FileManager.default.removeItem(at: url) }.value
            }
        }
    }
    func stop(discard: Bool = false) async -> AudioCaptureResult {
        generation += 1
        // Detach this session before the await. A cancelled stop may finish
        // after a successor starts and must never consume its collector.
        let finishedStream = continuation, current = collector
        continuation = nil
        collector = nil
        await input.stop()
        finishedStream?.finish()
        let result =
            await current?.value
            ?? AudioCaptureResult(
                recording: PCMRecording(samples: [], sampleRate: 16_000), elapsed: 0,
                receivedBuffers: 0)
        if discard, let url = result.audioURL {
            await Task.detached { try? FileManager.default.removeItem(at: url) }.value
        }
        return result
    }
    func shutdown() async {
        discard()
        await input.shutdown()
    }
    enum CaptureError: Error, LocalizedError {
        case permission, unavailable, selectedUnavailable, overloaded
        var errorDescription: String? {
            switch self {
            case .permission:
                "Allow microphone access in System Settings → Privacy & Security → Microphone."
            case .unavailable: "No microphone is available."
            case .selectedUnavailable:
                "The selected microphone is unavailable. Reconnect it or choose Automatic in Voice settings."
            case .overloaded: "Audio capture could not keep up with the microphone."
            }
        }
    }
}

/// Device negotiation can block. Keep native capture in a disposable child process;
/// retired instances clean up independently without blocking a new hold.
private actor MicrophoneInput {
    private struct Route: Equatable {
        let input: AudioDeviceID
        let output: AudioDeviceID
    }
    private var engine: MicrophoneWorker?
    private var graphRetirement: Task<Void, Never>?
    private var preparedRoute: Route?
    private let log = Logger(subsystem: "run.lambda.sting.prototype", category: "dictation")
    private var activity = MicrophoneActivity()
    private var startedAt = 0.0
    private var recoveryAttempts = 0
    private var routeFailures = 0
    private var silentRecoveryAttempted = false
    private var selectedInput: AudioDeviceID?
    private var deviceUID = ""
    private var automaticFallback: (route: Route, device: AudioDeviceID)?
    private(set) var displayName: String?

    private var continuation: AsyncThrowingStream<MicrophoneCapture.Packet, any Error>.Continuation?

    func configure(deviceUID: String) async {
        guard self.deviceUID != deviceUID else { return }
        await stopGraph()
        self.deviceUID = deviceUID
        selectedInput = nil
        automaticFallback = nil
    }

    func prepare() async throws -> Double {
        await graphRetirement?.value
        try Task.checkCancellation()
        if !deviceUID.isEmpty {
            guard let selected = MicrophoneDevices.available().first(where: { $0.uid == deviceUID })
            else {
                throw MicrophoneCapture.CaptureError.selectedUnavailable
            }
            if selectedInput != selected.id {
                await stopGraph()
                selectedInput = selected.id
            }
        }
        let route = try currentRoute()
        if deviceUID.isEmpty {
            if let fallback = automaticFallback, fallback.route == route,
                MicrophoneDevices.available().contains(where: { $0.id == fallback.device })
            {
                selectedInput = fallback.device
            } else {
                automaticFallback = nil
                let preferred = MicrophoneDevices.automaticInput(
                    in: MicrophoneDevices.available(), defaultID: route.input)
                selectedInput = preferred?.id
                if let selectedInput, selectedInput != route.input {
                    automaticFallback = (route, selectedInput)
                }
            }
        }
        if preparedRoute != route { await stopGraph() }
        preparedRoute = route
        let resolvedInput = selectedInput ?? route.input
        displayName = MicrophoneDevices.available().first(where: { $0.id == resolvedInput })?.name
        if engine == nil {
            log.notice("Opening microphone capture session \(resolvedInput)")
            engine = MicrophoneWorker(deviceID: resolvedInput)
        }
        return try await engine!.prepare()
    }

    func start(
        _ continuation: AsyncThrowingStream<MicrophoneCapture.Packet, any Error>.Continuation
    ) async throws {
        do {
            try await startConfigured(continuation)
        } catch {
            // An unavailable wireless input may fail before it can deliver
            // silence. Apply the same Automatic fallback at startup as well.
            guard !(error is CancellationError), deviceUID.isEmpty,
                let route = try? currentRoute(),
                let builtIn = MicrophoneDevices.available().first(where: \.isBuiltIn)?.id,
                builtIn != (selectedInput ?? route.input)
            else { throw error }
            await stopGraph()
            selectedInput = builtIn
            automaticFallback = (route, builtIn)
            log.notice("Default microphone failed to start; trying built-in microphone \(builtIn)")
            try await startConfigured(continuation)
        }
    }

    private func startConfigured(
        _ continuation: AsyncThrowingStream<MicrophoneCapture.Packet, any Error>.Continuation
    ) async throws {
        try Task.checkCancellation()
        // Recheck at the actual hold, including changes after idle prewarming.
        _ = try await prepare()
        // Device discovery is synchronous. A cancelled hold must not start
        // capturing later merely because that discovery finally returned.
        try Task.checkCancellation()
        self.continuation = continuation
        guard let engine else { throw MicrophoneCapture.CaptureError.unavailable }
        let activity = MicrophoneActivity()
        self.activity = activity
        try await engine.start { recording in
            activity.record(recording.samples)
            let packet = MicrophoneCapture.Packet.samples(recording)
            if case .dropped = continuation.yield(packet) {
                continuation.finish(throwing: MicrophoneCapture.CaptureError.overloaded)
            }
        }
        try Task.checkCancellation()
        // Native startup can take longer than the input-health grace period.
        // Count silence from readiness, not from the request to start, or the
        // first watchdog tick can tear down an engine that just became ready.
        startedAt = ProcessInfo.processInfo.systemUptime
        let rate = await engine.sampleRate
        log.notice(
            "Microphone started on input \(self.selectedInput ?? self.preparedRoute?.input ?? 0), rate \(rate)"
        )
    }

    /// Poll even while callbacks arrive: disconnected wireless/Continuity inputs
    /// can keep delivering zero-filled PCM. Never change the system-wide route.
    func checkInput() async throws {
        guard continuation != nil else { return }
        do {
            try await refreshInput()
            routeFailures = 0
        } catch {
            // Wireless handoffs can briefly have no usable device or format.
            // Keep the recording stream open while the route settles.
            routeFailures += 1
            guard routeFailures < 6, recoveryAttempts < 3 else { throw error }
            log.notice("Waiting for microphone route to settle, attempt \(self.routeFailures)")
            await stopGraph()
        }
    }

    private func refreshInput() async throws {
        let route = try currentRoute()
        let now = ProcessInfo.processInfo.systemUptime
        if route != preparedRoute {
            if preparedRoute != nil {
                if deviceUID.isEmpty {
                    selectedInput = nil
                    automaticFallback = nil
                }
                recoveryAttempts = 0
                silentRecoveryAttempted = false
            }
            log.notice("System audio route changed; rebuilding microphone input")
            try await recover()
            return
        }
        let status = activity.snapshot()
        let stalled = status.isStalled(since: startedAt, now: now)
        let running = await engine?.isRunning == true
        if !running || stalled {
            guard recoveryAttempts < 3 else { throw MicrophoneCapture.CaptureError.unavailable }
            recoveryAttempts += 1
            log.notice("Rebuilding stalled microphone input, attempt \(self.recoveryAttempts)")
            try await recover()
        } else if status.isSilent(since: startedAt, now: now), !silentRecoveryAttempted {
            silentRecoveryAttempted = true
            // Only use a physical built-in microphone as the fallback. Do not
            // probe arbitrary virtual devices or other connected microphones.
            if deviceUID.isEmpty,
                let builtIn = MicrophoneDevices.available().first(where: \.isBuiltIn)?.id,
                builtIn != (selectedInput ?? route.input)
            {
                selectedInput = builtIn
                automaticFallback = (route, builtIn)
                log.notice(
                    "Selected input is delivering silence; falling back to built-in microphone \(builtIn)"
                )
            } else {
                log.notice("Selected input is delivering silence; rebuilding microphone input once")
            }
            try await recover()
        }
    }

    private func recover() async throws {
        guard let continuation else { return }
        await stopGraph()
        _ = try await prepare()
        try await start(continuation)
    }

    func stop() async {
        continuation = nil
        recoveryAttempts = 0
        routeFailures = 0
        silentRecoveryAttempted = false
        // Preserve the configured, stopped session for the next hold. Device
        // or route changes still discard it in configure()/prepare().
        await engine?.stop()
    }

    private func stopGraph() async {
        let previous = engine, retiring = graphRetirement
        // Negotiate a fresh helper after route changes.
        engine = nil
        preparedRoute = nil
        let work = Task {
            await retiring?.value
            await previous?.shutdown()
            await previous?.waitForShutdown()
        }
        graphRetirement = work
        await work.value
    }

    func shutdown() async {
        continuation = nil
        await stopGraph()
    }

    private func currentRoute() throws -> Route {
        func device(_ selector: AudioObjectPropertySelector) throws -> AudioDeviceID {
            var address = AudioObjectPropertyAddress(
                mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            var id = AudioDeviceID(kAudioObjectUnknown),
                size = UInt32(MemoryLayout<AudioDeviceID>.size)
            guard
                AudioObjectGetPropertyData(
                    AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr
            else {
                throw MicrophoneCapture.CaptureError.unavailable
            }
            return id
        }
        let route = try Route(
            input: device(kAudioHardwarePropertyDefaultInputDevice),
            output: device(kAudioHardwarePropertyDefaultOutputDevice))
        guard route.input != kAudioObjectUnknown else {
            throw MicrophoneCapture.CaptureError.unavailable
        }
        return route
    }
}

/// Small synchronized state shared with the real-time callback. No actor hops
/// or UI work occur on the audio thread.
private final class MicrophoneActivity: @unchecked Sendable {
    private let lock = NSLock()
    private var health = MicrophoneInputHealth()

    func record(_ samples: [Float]) {
        lock.lock()
        health.record(samples, at: ProcessInfo.processInfo.systemUptime)
        lock.unlock()
    }

    func snapshot() -> MicrophoneInputHealth {
        lock.lock()
        defer { lock.unlock() }
        return health
    }
}
