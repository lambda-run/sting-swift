import Foundation

/// Opt-in launch timings. Records fixed stage names only, never workspace content.
public enum StartupTrace {
    public static let enabled = ProcessInfo.processInfo.environment["STING_PROFILE_STARTUP"] == "1"
    private static let sink = Sink()
    public static func mark(_ stage: String, at time: Double = ProcessInfo.processInfo.systemUptime)
    {
        guard enabled else { return }
        sink.mark(stage, at: time)
    }
    private final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded = Set<String>()
        func mark(_ stage: String, at time: Double) {
            lock.lock()
            defer { lock.unlock() }
            guard recorded.insert(stage).inserted,
                let data = try? JSONSerialization.data(
                    withJSONObject: [
                        "stage": stage, "uptime": time,
                        "wall_time": Date().timeIntervalSince1970
                            - (ProcessInfo.processInfo.systemUptime - time),
                        "pid": ProcessInfo.processInfo.processIdentifier,
                    ], options: [.sortedKeys])
            else { return }
            FileHandle.standardError.write(Data("STING_STARTUP ".utf8) + data + Data([10]))
        }
    }
}
