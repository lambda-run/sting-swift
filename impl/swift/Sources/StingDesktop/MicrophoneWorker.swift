import Foundation
import Darwin
import OSLog
import StingProviders
import StingSpeech

private let microphoneWorkerLog = Logger(
    subsystem: "run.lambda.sting.prototype", category: "dictation")

/// The UI process never owns a native capture engine. A wedged native call can be
/// stopped by killing only this child, without blocking the application's quit.
actor MicrophoneWorker {
    enum Reply: Equatable { case prepared, started, stopped }
    private let deviceID: UInt32
    private let executableURL: URL
    private let arguments: [String]
    private var process: Process?
    private var reader: AsyncPipeReader?
    private var writer: AsyncPipeWriter?
    private var readTask: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var slowStartProbe: Task<Void, Never>?
    private var pending: (Reply, CheckedContinuation<Void, any Error>)?
    private var preparation: Task<Double, any Error>?
    private var preparationID = UUID()
    private var retirement: Task<Void, Never>?
    private var generation = 0
    private var prepared = false
    private(set) var sampleRate = 0.0
    private(set) var isRunning = false
    private var receiveSamples: (@Sendable (PCMRecording) -> Void)?

    init(deviceID: UInt32, executableURL: URL? = nil, arguments: [String]? = nil) {
        self.deviceID = deviceID
        self.executableURL =
            executableURL ?? Bundle.main.executableURL
            ?? URL(fileURLWithPath: CommandLine.arguments[0])
        self.arguments = arguments ?? ["--microphone-engine-helper", String(deviceID)]
    }

    func prepare() async throws -> Double {
        if prepared { return sampleRate }
        if let preparation { return try await preparation.value }
        let id = UUID()
        preparationID = id
        let work = Task {
            await retirement?.value
            try Task.checkCancellation()
            try launch()
            try await request(nil, reply: .prepared, seconds: 8)
            return sampleRate
        }
        preparation = work
        do {
            let rate = try await work.value
            if preparationID == id { preparation = nil }
            return rate
        } catch {
            if preparationID == id { preparation = nil }
            throw error
        }
    }

    func start(_ samples: @escaping @Sendable (PCMRecording) -> Void) async throws {
        _ = try await prepare()
        receiveSamples = samples
        try await request(1, reply: .started, seconds: 8)
    }

    func stop() async {
        guard process != nil else { return }
        if pending != nil {
            shutdown()
            return
        }
        guard isRunning else { return }
        do { try await request(2, reply: .stopped, seconds: 0.75) } catch { shutdown() }
        receiveSamples = nil
    }

    func shutdown() {
        generation += 1
        preparationID = UUID()
        preparation?.cancel()
        preparation = nil
        timeout?.cancel()
        timeout = nil
        slowStartProbe?.cancel()
        slowStartProbe = nil
        let waiter = pending
        pending = nil
        waiter?.1.resume(throwing: CancellationError())
        let child = process, output = reader, input = writer, reading = readTask,
            previous = retirement
        process = nil
        reader = nil
        writer = nil
        readTask = nil
        prepared = false
        isRunning = false
        receiveSamples = nil
        if let child {
            // EOF asks the native owner to stop and release its session. Keep
            // draining stdout until it exits so a final PCM write cannot block
            // that cleanup. Force termination is only the bounded fallback.
            retirement = Self.retire(
                child, input: input, output: output, reading: reading, after: previous)
        } else {
            input?.cancel()
            output?.cancel()
            reading?.cancel()
        }
    }

    func waitForShutdown() async { await retirement?.value }

    private nonisolated static func retire(
        _ child: Process, input: AsyncPipeWriter?, output: AsyncPipeReader?,
        reading: Task<Void, Never>?, after previous: Task<Void, Never>?
    ) -> Task<Void, Never> {
        Task.detached {
            await previous?.value
            input?.cancel()
            for _ in 0..<40 {
                if !child.isRunning { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
            if child.isRunning {
                microphoneWorkerLog.error(
                    "Microphone helper \(child.processIdentifier) did not release within one second; terminating"
                )
                _ = Darwin.kill(child.processIdentifier, SIGKILL)
            } else {
                microphoneWorkerLog.notice(
                    "Microphone helper \(child.processIdentifier) released; exit status \(child.terminationStatus)"
                )
            }
            reading?.cancel()
            output?.cancel()
        }
    }

    private func launch() throws {
        let child = Process(), output = Pipe(), input = Pipe()
        child.executableURL = executableURL
        child.arguments = arguments
        child.standardOutput = output
        child.standardInput = input
        child.standardError = FileHandle.nullDevice
        let reader = try AsyncPipeReader(output.fileHandleForReading)
        let writer = try AsyncPipeWriter(input.fileHandleForWriting)
        try child.run()
        try? output.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        try? input.fileHandleForReading.close()
        try? input.fileHandleForWriting.close()
        self.process = child
        self.reader = reader
        self.writer = writer
        let session = generation
        readTask = Task { [weak self] in
            var decoder = MicrophoneWireDecoder()
            do {
                while let data = try await reader.read() {
                    for event in try decoder.append(data) {
                        await self?.receive(event, session: session)
                    }
                }
                await self?.failed(SpeechError.invalidAudio, session: session)
            } catch { await self?.failed(error, session: session) }
        }
    }

    private func request(_ command: UInt8?, reply: Reply, seconds: Double) async throws {
        try Task.checkCancellation()
        guard pending == nil, let writer else { throw SpeechError.invalidAudio }
        let session = generation
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (waiter: CheckedContinuation<Void, any Error>) in
                pending = (reply, waiter)
                if reply == .started, let child = process,
                    arguments.first?.hasPrefix("--microphone-") == true
                {
                    let pid = child.processIdentifier
                    slowStartProbe = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        guard let self, await self.isAwaitingStart(session) else { return }
                        await Self.sampleSlowStart(pid)
                    }
                }
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                    await self?.failed(
                        NSError(
                            domain: "StingMicrophone", code: 2,
                            userInfo: [
                                NSLocalizedDescriptionKey:
                                    "The microphone helper did not respond in time."
                            ]), session: session)
                }
                if let command {
                    Task { [weak self] in
                        do { try await writer.write(Data([command])) } catch {
                            await self?.failed(error, session: session)
                        }
                    }
                }
            }
        } onCancel: {
            Task { await self.cancel(session: session) }
        }
    }

    private func cancel(session: Int) { if session == generation { shutdown() } }
    private func isAwaitingStart(_ session: Int) -> Bool {
        generation == session && pending?.0 == .started
    }
    private nonisolated static func sampleSlowStart(_ pid: pid_t) async {
        let directory = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sting/diagnostics/microphone", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let file = directory.appendingPathComponent(
                "startup-\(pid)-\(Int(Date().timeIntervalSince1970)).sample.txt")
            let sample = Process()
            sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            sample.arguments = [String(pid), "1", "1", "-file", file.path]
            let diagnostic = file.appendingPathExtension("log")
            FileManager.default.createFile(
                atPath: diagnostic.path, contents: nil,
                attributes: [.posixPermissions: 0o600])
            let output = try FileHandle(forWritingTo: diagnostic)
            defer { try? output.close() }
            sample.standardOutput = output
            sample.standardError = output
            try sample.run()
            // Symbolication of a debug binary can outlast the one-second
            // sampling interval. Keep it bounded by the startup deadline.
            let until = ProcessInfo.processInfo.systemUptime + 6
            while sample.isRunning, !Task.isCancelled, ProcessInfo.processInfo.systemUptime < until
            {
                try? await Task.sleep(for: .milliseconds(25))
            }
            if sample.isRunning { sample.terminate() }
            if FileManager.default.fileExists(atPath: file.path) {
                microphoneWorkerLog.notice(
                    "Slow microphone startup diagnostic: \(file.path,privacy:.public)")
            } else if !Task.isCancelled {
                microphoneWorkerLog.error(
                    "Microphone stack capture did not complete; sampler output: \(diagnostic.path,privacy:.public)"
                )
            }
        } catch {
            microphoneWorkerLog.error(
                "Could not collect microphone startup diagnostic: \(error.localizedDescription,privacy:.public)"
            )
        }
    }
    private func failed(_ error: any Error, session: Int) {
        guard session == generation else { return }
        let waiter = pending
        pending = nil
        shutdown()
        waiter?.1.resume(throwing: error)
    }
    private func receive(_ event: MicrophoneWireEvent, session: Int) {
        guard session == generation else { return }
        let reply: Reply?
        switch event {
        case .prepared(let rate):
            sampleRate = rate
            prepared = true
            reply = .prepared
        case .started:
            isRunning = true
            reply = .started
        case .stopped:
            isRunning = false
            reply = .stopped
        case .samples(let audio):
            receiveSamples?(audio)
            if !audio.samples.isEmpty { isRunning = true }
            reply = pending?.0 == .started && !audio.samples.isEmpty ? .started : nil
        case .failure(let message):
            failed(
                NSError(
                    domain: "StingMicrophone", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: message]), session: session)
            return
        }
        if let reply, pending?.0 == reply {
            let waiter = pending
            pending = nil
            timeout?.cancel()
            timeout = nil
            slowStartProbe?.cancel()
            slowStartProbe = nil
            waiter?.1.resume()
        }
    }
    deinit {
        timeout?.cancel()
        slowStartProbe?.cancel()
        if let process {
            _ = Self.retire(
                process, input: writer, output: reader, reading: readTask, after: retirement)
        } else {
            reader?.cancel()
            writer?.cancel()
            readTask?.cancel()
        }
    }
}
