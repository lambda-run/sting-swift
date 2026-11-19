// Opt-in physical microphone check. Compile with MicrophoneWorker.swift and
// StingProtocol/StingProviders/StingSpeech, then pass signed app path + device ID.
// Audio is counted and discarded; no recording or transcript is saved.
import Foundation
import StingSpeech

private final class ReceivedAudio: @unchecked Sendable {
    private let lock = NSLock()
    private var frames = 0
    func receive(_ audio: PCMRecording) {
        lock.lock()
        frames += audio.samples.count
        lock.unlock()
    }
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return frames
    }
}

@main enum MicrophoneLifecycleCheck {
    static func main() async throws {
        guard CommandLine.arguments.count == 3, let device = UInt32(CommandLine.arguments[2]) else {
            throw NSError(
                domain: "Check", code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Pass signed Sting executable path and input device ID."
                ])
        }
        let executable = URL(fileURLWithPath: CommandLine.arguments[1])
        func make() -> MicrophoneWorker {
            MicrophoneWorker(deviceID: device, executableURL: executable)
        }
        func record(_ worker: MicrophoneWorker, seconds: Double, label: String) async throws {
            let audio = ReceivedAudio(), began = Date()
            do {
                try await worker.start { audio.receive($0) }
                let startup = Date().timeIntervalSince(began)
                try await Task.sleep(for: .seconds(seconds))
                await worker.stop()
                guard audio.count > 0 else { throw SpeechError.invalidAudio }
                print("\(label): start \(String(format:"%.3f",startup))s, \(audio.count) frames")
            } catch {
                await worker.shutdown()
                await worker.waitForShutdown()
                throw error
            }
        }
        let sustained = make()
        _ = try await sustained.prepare()
        try await record(sustained, seconds: 20, label: "sustained recording")
        try await Task.sleep(for: .seconds(15))
        try await record(sustained, seconds: 0.3, label: "restart after idle")
        await sustained.shutdown()
        await sustained.waitForShutdown()
        for index in 1...10 {
            let worker = make()
            _ = try await worker.prepare()
            let starting = Task { try await worker.start { _ in } }
            try await Task.sleep(for: .milliseconds(20))
            await worker.stop()
            do { try await starting.value } catch is CancellationError {}
            await worker.shutdown()
            await worker.waitForShutdown()
            let next = make()
            try await record(next, seconds: 0.3, label: "after cancel/exit \(index)")
            await next.shutdown()
            await next.waitForShutdown()
        }
        print("Passed sustained capture, idle reuse, and ten cancellation/teardown/restart cycles.")
    }
}
