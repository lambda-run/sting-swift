import Foundation
import StingProviders
import StingRender

@MainActor
package final class WorkspaceDiagnostics {
    private final class PendingWrite: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        func cancel() { lock.withLock { cancelled = true } }
        var isCancelled: Bool { lock.withLock { cancelled } }
    }

    package private(set) var events: [String] = []
    package private(set) var scrollEvents: [String] = []
    package private(set) var statistics = FrameStatistics()
    private var sequence = 0
    private var pendingFrame: Int?
    private var flushTask: Task<Void, Never>?
    private var pendingWrite: PendingWrite?
    private var pendingEcho: [String] = []
    private let scrollLoggingEnabled: Bool
    private let flushDelay: Duration
    private let outputURL: URL?
    private let fileIO = FileIO(label: "sting.workspace-diagnostics")
    private let write: @Sendable (String, URL) throws -> Void
    package private(set) lazy var logURL =
        outputURL
        ?? FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-scroll-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString).log")

    package init(
        scrollLoggingEnabled: Bool = ProcessInfo.processInfo.environment["STING_DEBUG_SCROLL"]
            == "1",
        flushDelay: Duration = .milliseconds(500), logURL: URL? = nil,
        write: @escaping @Sendable (String, URL) throws -> Void = {
            try $0.write(to: $1, atomically: true, encoding: .utf8)
        }
    ) {
        self.scrollLoggingEnabled = scrollLoggingEnabled
        self.flushDelay = flushDelay
        self.outputURL = logURL
        self.write = write
    }

    package func record(_ event: String) {
        events.append(Self.timestamped(event))
        if events.count > 40 { events.removeFirst(events.count - 40) }
    }

    package func beginScroll() -> Int {
        sequence += 1
        return sequence
    }

    package func expectFrame(_ sequence: Int) { pendingFrame = sequence }

    package func takePendingFrame() -> Int? {
        defer { pendingFrame = nil }
        return pendingFrame
    }

    package func recordScroll(_ event: String, report: @escaping @MainActor () -> String?) {
        let line = Self.timestamped(event)
        scrollEvents.append(line)
        if scrollEvents.count > 120 { scrollEvents.removeFirst(scrollEvents.count - 120) }
        guard scrollLoggingEnabled else { return }
        pendingEcho.append("STING_SCROLL " + line)
        if pendingEcho.count > 120 { pendingEcho.removeFirst(pendingEcho.count - 120) }
        guard flushTask == nil else { return }
        let pending = PendingWrite()
        pendingWrite = pending
        let delay = flushDelay
        flushTask = Task { [weak self] in
            defer { self?.finish(pending) }
            do {
                try await Task.sleep(for: delay)
                guard !pending.isCancelled, let text = report(),
                    let output = self?.output(for: pending)
                else { return }
                try await output.io.run {
                    guard !pending.isCancelled else { return }
                    if !output.echo.isEmpty {
                        FileHandle.standardError.write(
                            Data((output.echo.joined(separator: "\n") + "\n").utf8))
                    }
                    try output.write(text, output.url)
                }
            } catch {}
        }
    }

    private func output(for pending: PendingWrite) -> (
        io: FileIO, url: URL, echo: [String], write: @Sendable (String, URL) throws -> Void
    )? {
        guard pendingWrite === pending else { return nil }
        let echo = pendingEcho
        pendingEcho.removeAll(keepingCapacity: true)
        return (fileIO, logURL, echo, write)
    }

    private func finish(_ pending: PendingWrite) {
        guard pendingWrite === pending else { return }
        pendingWrite = nil
        flushTask = nil
    }

    package func recordFrame(at time: Double, duration: Double) {
        statistics.record(at: time, cpuDuration: duration)
    }

    package func resetStatistics() { statistics = FrameStatistics() }

    package func cancel() {
        pendingWrite?.cancel()
        pendingWrite = nil
        flushTask?.cancel()
        flushTask = nil
        pendingEcho.removeAll(keepingCapacity: true)
        pendingFrame = nil
    }

    private static func timestamped(_ event: String) -> String {
        String(format: "%.3f", ProcessInfo.processInfo.systemUptime) + " " + event
    }

    deinit {
        pendingWrite?.cancel()
        flushTask?.cancel()
    }
}
