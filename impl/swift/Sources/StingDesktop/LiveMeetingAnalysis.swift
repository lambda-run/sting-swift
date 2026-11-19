import Foundation
import Darwin
import StingSpeech

/// Disk-backed PCM spool keeps microphone delivery independent of inference.
/// One helper keeps its speaker state for the entire recording.
actor LiveMeetingAnalysis {
    private var root: URL?
    private var writer: FileHandle?
    private var child: Process?
    private var input: Pipe?
    private var task: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var finished = false
    private var beforeStart: [Float] = []
    private var stopped = false
    private var sent: UInt64 = 0
    private var latest: SpeakerDiarization?
    private var callback: (@MainActor @Sendable (SpeakerDiarization) -> Void)?

    func start(models: URL, transcriptionModels: URL,
               update: @escaping @MainActor @Sendable (SpeakerDiarization) -> Void) throws {
        guard !stopped else { throw CancellationError() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let spool = root.appendingPathComponent("audio.f32")
        FileManager.default.createFile(atPath: spool.path, contents: nil, attributes: [.posixPermissions: 0o600])
        writer = try FileHandle(forWritingTo: spool)
        if !beforeStart.isEmpty {
            try beforeStart.withUnsafeBytes { try writer?.write(contentsOf: Data($0)) }
            beforeStart = []
        }
        self.root = root
        callback = update
        let child = Process(), pipe = Pipe()
        child.executableURL = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .deletingLastPathComponent().appendingPathComponent("sting-diarize")
        child.arguments = [models.path, transcriptionModels.path, "--live", root.appendingPathComponent("result.json").path]
        child.standardInput = pipe
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        self.child = child
        input = pipe
        task = Task { await pump(spool: spool) }
        progressTask = Task { await pollProgress() }
    }
    func offer(_ recording: PCMRecording) throws {
        guard !finished else { return }
        let samples = try recording.resampled(to: 16_000).samples
        guard let writer else { beforeStart.append(contentsOf: samples); return }
        try samples.withUnsafeBytes { try writer.write(contentsOf: Data($0)) }
    }
    private func pump(spool: URL) async {
        do {
            let reader = try FileHandle(forReadingFrom: spool)
            defer { try? reader.close() }
            while !Task.isCancelled, let child {
                if let data = try reader.read(upToCount: 64_000), !data.isEmpty {
                    // File-backed input is independently drained by the child;
                    // writes run off the microphone actor and UI thread.
                    let handle = input!.fileHandleForWriting
                    try await Task.detached { try handle.write(contentsOf: data) }.value
                    sent += UInt64(data.count)
                } else if finished {
                    try? input?.fileHandleForWriting.close()
                }
                if !child.isRunning { break }
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {}
    }
    private func pollProgress() async {
        var previous: Data?
        while !Task.isCancelled {
            if let root, let data = try? Data(contentsOf: root.appendingPathComponent("result.json")),
               data != previous, let report = try? JSONDecoder().decode(SpeakerDiarization.self, from: data) {
                previous = data
                latest = report
                await callback?(report)
            }
            if child?.isRunning != true { break }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
    }
    func finish() async -> SpeakerDiarization? {
        finished = true
        try? writer?.close()
        writer = nil
        let deadline = ContinuousClock.now.advanced(by: .seconds(120))
        while child?.isRunning == true, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if child?.isRunning != true { await task?.value; await progressTask?.value }
        let result = latest
        await cancel()
        return result
    }
    func cancel() async {
        stopped = true
        finished = true
        try? writer?.close()
        writer = nil
        try? input?.fileHandleForWriting.close()
        if let child, child.isRunning {
            child.terminate()
            for _ in 0..<20 where child.isRunning { try? await Task.sleep(for: .milliseconds(50)) }
            if child.isRunning { kill(child.processIdentifier, SIGKILL) }
        }
        task?.cancel()
        progressTask?.cancel()
        // Closing the pipe releases a blocked writer before removing the spool.
        await task?.value
        task = nil
        await progressTask?.value
        progressTask = nil
        child = nil
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
    }
}
