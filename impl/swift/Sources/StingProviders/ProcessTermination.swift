import Foundation
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// Capture the group only immediately after our own spawn. Never signal Sting's
/// process group. This contains ordinary descendants, not intentional setsid escapes.
struct ProcessTermination: Sendable {
    let pid: Int32
    private let target: Int32
    init(pid: Int32) {
        self.pid = pid
        target = getpgid(pid) == pid ? -pid : pid
    }
    func stop() async {
        guard pid > 1 else { return }
        _ = kill(target, SIGTERM)
        // Use an uncancelled cleanup task: caller cancellation must not skip
        // escalation or turn the grace period into a busy loop.
        await Task.detached {
            for _ in 0..<25 {
                if kill(target, 0) != 0, errno == ESRCH { return }
                try? await Task.sleep(for: .milliseconds(20))
            }
            _ = kill(target, SIGKILL)
        }.value
    }
}
