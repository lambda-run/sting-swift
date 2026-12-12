import Foundation
import Darwin
import StingSpeech

/// Post-delivery work is serialized and bounded; no model loading on the UI actor.
actor DictationDiarization {
    private let executable: URL
    private let models: URL
    private let transcriptionModels: URL
    private var tail: Task<Void, Never>?
    private var jobs: [URL: Task<Void, Never>] = [:]

    init(transcriptionModels: URL) {
        self.transcriptionModels = transcriptionModels
        models =
            ProcessInfo.processInfo.environment["STING_NEMOTRON_MODELS"].map {
                URL(fileURLWithPath: $0)
            }
            ?? transcriptionModels.deletingLastPathComponent().appendingPathComponent("nemotron-3")
        executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .deletingLastPathComponent().appendingPathComponent("sting-diarize")
    }

    @discardableResult
    func enqueue(entry: URL, history: DictationHistory, rerun: Bool = false,
                 matchingDuration: Double? = nil,
                 completion: (@MainActor @Sendable (SpeakerDiarization) async -> Void)? = nil) async -> Bool {
        let key = entry.standardizedFileURL
        guard jobs[key] == nil else {
            if rerun { await completion?(.init(status: .failed, error: "Speaker analysis is already queued for this meeting.")) }
            return false
        }
        guard jobs.count < 3 else {
            let result = SpeakerDiarization(status: .failed, error: "Speaker analysis queue is full.")
            if !rerun { try? await history.setDiarization(result, for: entry, matchingDuration: matchingDuration) }
            await completion?(result)
            return false
        }
        let previous = tail
        let task = Task {
            if !rerun {
                try? await history.setDiarization(.init(status: .pending), for: entry, matchingDuration: matchingDuration)
            }
            await previous?.value
            do {
                try Task.checkCancellation()
                guard let audio = try await history.audioURL(for: entry),
                      FileManager.default.fileExists(atPath: audio.path)
                else {
                    throw NSError(domain: "StingDiarization", code: 4,
                        userInfo: [NSLocalizedDescriptionKey: "The saved recording is unavailable."])
                }
                let result = try await analyze(audio: audio) { progress in
                    guard !rerun else { return }
                    try? await history.setDiarization(progress, for: entry, matchingDuration: matchingDuration)
                    await completion?(progress)
                }
                try Task.checkCancellation()
                guard result.status == .complete else { throw SpeechError.invalidAudio }
                try await history.setDiarization(result, for: entry, matchingDuration: matchingDuration)
                await completion?(result)
            } catch is CancellationError {
                // A newer recording or shutdown superseded this job.
            } catch {
                let result = SpeakerDiarization(status: .failed, error: error.localizedDescription)
                if !rerun { try? await history.setDiarization(result, for: entry, matchingDuration: matchingDuration) }
                await completion?(result)
            }
            jobs[key] = nil
            if jobs.isEmpty { tail = nil }
        }
        jobs[key] = task
        tail = task
        return true
    }

    func shutdown() async {
        let active = Array(jobs.values)
        active.forEach { $0.cancel() }
        for task in active { await task.value }
    }

    private func analyze(audio: URL,
                         progress: @escaping @Sendable (SpeakerDiarization) async -> Void) async throws -> SpeakerDiarization {
        let executable = executable, models = models, transcriptionModels = transcriptionModels
        let cancellation = DiarizationCancellation()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .utility) {
                guard FileManager.default.isExecutableFile(atPath: executable.path),
                    FileManager.default.fileExists(
                        atPath: models.appendingPathComponent("Nemotron3Diarizer_fast32.mlmodelc")
                            .path)
                else {
                    throw NSError(
                        domain: "StingDiarization", code: 1,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "Speaker analysis needs sting-diarize and local Nemotron weights. Run scripts/models/fetch-nemotron.py and rebuild Sting."
                        ])
                }
                let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(
                    UUID().uuidString)
                try FileManager.default.createDirectory(
                    at: temporary, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                defer { try? FileManager.default.removeItem(at: temporary) }
                let output = temporary.appendingPathComponent("speakers.json")
                let child = Process()
                child.executableURL = executable
                child.arguments = [models.path, transcriptionModels.path, audio.path, output.path]
                child.standardOutput = FileHandle.nullDevice
                child.standardError = FileHandle.nullDevice
                try cancellation.check()
                try child.run()
                let deadline = ProcessInfo.processInfo.systemUptime + 600
                var lastProgress: Data?
                var nextPoll = ProcessInfo.processInfo.systemUptime
                while child.isRunning {
                    if ProcessInfo.processInfo.systemUptime >= nextPoll {
                        nextPoll = ProcessInfo.processInfo.systemUptime + 1
                        if let size = try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                           size <= 16_777_216, let data = try? Data(contentsOf: output),
                           data != lastProgress,
                           let report = try? JSONDecoder().decode(SpeakerDiarization.self, from: data),
                           report.status == .pending {
                            lastProgress = data
                            await progress(report)
                        }
                    }
                    if cancellation.isCancelled || ProcessInfo.processInfo.systemUptime > deadline {
                        child.terminate()
                        // A wedged Core ML call must not keep the queue or shutdown alive.
                        for _ in 0..<20 where child.isRunning {
                            try? await Task.sleep(for: .milliseconds(50))
                        }
                        if child.isRunning { kill(child.processIdentifier, SIGKILL) }
                        throw NSError(
                            domain: "StingDiarization", code: 2,
                            userInfo: [
                                NSLocalizedDescriptionKey:
                                    cancellation.isCancelled
                                    ? "Speaker analysis cancelled." : "Speaker analysis timed out."
                            ])
                    }
                    try await Task.sleep(for: .milliseconds(50))
                }
                try cancellation.check()
                guard child.terminationStatus == 0 else {
                    throw NSError(
                        domain: "StingDiarization", code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "Local speaker analysis failed."])
                }
                let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 16_777_216 else { throw SpeechError.invalidAudio }
                return try JSONDecoder().decode(
                    SpeakerDiarization.self, from: Data(contentsOf: output))
            }.value
        } onCancel: {
            cancellation.cancel()
        }
    }
}

private final class DiarizationCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
    func check() throws { if isCancelled { throw CancellationError() } }
}
