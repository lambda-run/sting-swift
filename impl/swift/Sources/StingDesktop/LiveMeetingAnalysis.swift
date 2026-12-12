import Foundation
import Darwin
import OSLog
import StingSpeech

/// Disk-backed PCM spool keeps microphone delivery independent of inference.
/// One helper keeps its speaker state for the entire recording.
actor LiveMeetingAnalysis {
    private let log = Logger(subsystem: "run.lambda.sting.prototype", category: "meeting-analysis")
    private var root: URL?
    private var writer: FileHandle?
    private var child: Process?
    private var input: Pipe?
    private var task: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var finished = false
    private var beforeStart: [Float] = []
    private var stopped = false
    private var failed = false
    private var failure: (@MainActor @Sendable () -> Void)?
    private var sent: UInt64 = 0
    private var latest: SpeakerDiarization?
    private var callback: (@MainActor @Sendable (SpeakerDiarization) async -> Void)?

    func start(models: URL, transcriptionModels: URL,
               failure: @escaping @MainActor @Sendable () -> Void,
               update: @escaping @MainActor @Sendable (SpeakerDiarization) -> Void) throws {
        guard !stopped, !finished else { throw CancellationError() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        self.root = root
        let spool = root.appendingPathComponent("audio.f32")
        FileManager.default.createFile(atPath: spool.path, contents: nil, attributes: [.posixPermissions: 0o600])
        writer = try FileHandle(forWritingTo: spool)
        if !beforeStart.isEmpty {
            try beforeStart.withUnsafeBytes { try writer?.write(contentsOf: Data($0)) }
            beforeStart = []
        }
        callback = update
        self.failure = failure
        let child = Process(), pipe = Pipe()
        child.executableURL = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .deletingLastPathComponent().appendingPathComponent("sting-diarize")
        child.arguments = [models.path, transcriptionModels.path, "--live", root.appendingPathComponent("result.json").path,
            spool.path]
        let descriptor = pipe.fileHandleForWriting.fileDescriptor
        guard fcntl(descriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        child.standardInput = pipe
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        log.notice("Speaker worker started pid=\(child.processIdentifier)")
        self.child = child
        input = pipe
        task = Task { await pump(spool: spool) }
        progressTask = Task { await pollProgress() }
    }
    func offer(_ recording: PCMRecording) throws {
        guard !finished, !failed else { return }
        let samples = try recording.resampled(to: 16_000).samples
        guard let writer else {
            // Startup only. Protect capture if temporary storage or launch fails.
            beforeStart.append(contentsOf: samples.prefix(max(0, 128_000 - beforeStart.count)))
            return
        }
        try samples.withUnsafeBytes { try writer.write(contentsOf: Data($0)) }
    }
    private func pump(spool: URL) async {
        do {
            let reader = try FileHandle(forReadingFrom: spool)
            defer { try? reader.close() }
            while !Task.isCancelled, !stopped, let child, let input {
                if let data = try reader.read(upToCount: 64_000), !data.isEmpty {
                    // File-backed input is independently drained by the child;
                    // writes run off the microphone actor and UI thread.
                    let handle = input.fileHandleForWriting
                    try await Task.detached { try handle.write(contentsOf: data) }.value
                    sent += UInt64(data.count)
                } else if finished {
                    try input.fileHandleForWriting.close()
                    break
                } else {
                    try await Task.sleep(for: .milliseconds(100))
                }
                if !child.isRunning { break }
            }
        } catch is CancellationError {
            return
        } catch {
            guard !stopped else { return }
            let code = error as NSError
            log.error("Speaker worker pipe failed sent_bytes=\(self.sent) domain=\(code.domain, privacy: .public) code=\(code.code)")
            await markFailed()
        }
    }
    private func pollProgress() async {
        var previous: Data?
        while !Task.isCancelled {
            let running = child?.isRunning == true
            if let root, let data = try? Data(contentsOf: root.appendingPathComponent("result.json")),
               data != previous, let report = try? JSONDecoder().decode(SpeakerDiarization.self, from: data) {
                previous = data
                latest = report
                await callback?(report)
            }
            if !running {
                if !stopped, let child, child.terminationStatus != 0 || !finished {
                    log.error("Speaker worker exited status=\(child.terminationStatus) bytes=\(self.sent) finishing=\(self.finished)")
                    await markFailed()
                }
                break
            }
            do { try await Task.sleep(for: .milliseconds(finished ? 750 : 100)) } catch { break }
        }
    }
    private func markFailed() async {
        guard !failed else { return }
        failed = true
        try? writer?.close()
        writer = nil
        await failure?()
    }

    func finish(progress: @escaping @MainActor @Sendable (SpeakerDiarization) async -> Void) async -> SpeakerDiarization? {
        callback = progress
        if let latest, latest.status == .pending { await progress(latest) }
        finished = true
        try? writer?.close()
        writer = nil
        var deadline = ContinuousClock.now.advanced(by: .seconds(120))
        var sentAtLastCheck = sent, updatesAtLastCheck = latest?.timing?.updates
        while !Task.isCancelled, child?.isRunning == true, ContinuousClock.now < deadline {
            if sent != sentAtLastCheck || latest?.timing?.updates != updatesAtLastCheck {
                deadline = ContinuousClock.now.advanced(by: .seconds(120))
                sentAtLastCheck = sent
                updatesAtLastCheck = latest?.timing?.updates
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        if child?.isRunning != true { await task?.value; await progressTask?.value }
        else if !Task.isCancelled {
            log.error("Speaker worker stopped making progress while saving sent_bytes=\(self.sent)")
        }
        let result = child?.isRunning == false && child?.terminationStatus == 0 ? latest : nil
        await cancel()
        return result
    }
    func cancel() async {
        stopped = true
        finished = true
        try? writer?.close()
        writer = nil
        if let child, child.isRunning {
            child.terminate()
            for _ in 0..<20 where child.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
            if child.isRunning { kill(child.processIdentifier, SIGKILL) }
        }
        task?.cancel()
        progressTask?.cancel()
        // Stop the reader first so any blocked write can return an error.
        await task?.value
        try? input?.fileHandleForWriting.close()
        input = nil
        task = nil
        await progressTask?.value
        progressTask = nil
        child = nil
        callback = nil
        failure = nil
        beforeStart = []
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }
}
