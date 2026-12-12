import Foundation
import Testing
@testable import StingAppKit
import StingProtocol
import StingRender

private final class DiagnosticWrites: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [(String, Bool)] = []
    func append(_ text: String) { lock.withLock { stored.append((text, Thread.isMainThread)) } }
    var values: [(String, Bool)] { lock.withLock { stored } }
}

@Suite @MainActor
struct WorkspaceCoordinatorTests {
    private enum Failure: Error { case transient }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        while !condition(), clock.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
        #expect(condition())
    }

    private func owner(columns: Int) -> [String: TerminalViewport] {
        ["shell": TerminalViewport("shell", in: Rect(0, 0, Double(columns) * 8, 300), priority: 1)]
    }

    @Test func failedTerminalResizeCanRetryAtTheSameSize() async throws {
        let coordinator = WorkspaceTerminalCoordinator(resizeDelay: .zero)
        var attempts = 0
        var failures = 0
        func update() {
            coordinator.update(
                owner(columns: 80),
                resize: { _, _ in
                    attempts += 1
                    if attempts == 1 { throw Failure.transient }
                }, onFailure: { _ in failures += 1 })
        }
        update()
        try await waitUntil { failures == 1 }
        update()
        try await waitUntil { attempts == 2 }
        update()
        try await Task.sleep(for: .milliseconds(10))
        #expect(attempts == 2)
    }

    @Test func staleFailureCannotInvalidateANewerSuccessfulResize() async throws {
        let coordinator = WorkspaceTerminalCoordinator(resizeDelay: .zero)
        var first: CheckedContinuation<Void, any Error>?
        var attempts = 0
        var failures = 0
        func update(columns: Int) {
            coordinator.update(
                owner(columns: columns),
                resize: { _, _ in
                    attempts += 1
                    if attempts == 1 {
                        try await withCheckedThrowingContinuation { first = $0 }
                    }
                }, onFailure: { _ in failures += 1 })
        }
        update(columns: 80)
        try await waitUntil { first != nil }
        update(columns: 100)
        try await waitUntil { attempts == 2 }
        first?.resume(throwing: Failure.transient)
        first = nil
        try await Task.sleep(for: .milliseconds(10))
        update(columns: 100)
        try await Task.sleep(for: .milliseconds(10))
        #expect(attempts == 2)
        #expect(failures == 0)
    }

    @Test func cancellingTerminalDebouncePreventsTheResize() async throws {
        let coordinator = WorkspaceTerminalCoordinator(resizeDelay: .milliseconds(25))
        var attempts = 0
        coordinator.update(
            owner(columns: 80), resize: { _, _ in attempts += 1 }, onFailure: { _ in })
        coordinator.cancel()
        try await Task.sleep(for: .milliseconds(40))
        #expect(attempts == 0)
    }

    @Test func disabledDiagnosticsKeepMemoryWithoutGeneratingOrWritingAReport() async throws {
        let writes = DiagnosticWrites()
        let diagnostics = WorkspaceDiagnostics(
            scrollLoggingEnabled: false, flushDelay: .zero,
            write: { text, _ in writes.append(text) })
        var reports = 0
        diagnostics.recordScroll("event") {
            reports += 1
            return "report"
        }
        try await Task.sleep(for: .milliseconds(10))
        #expect(diagnostics.scrollEvents.count == 1)
        #expect(reports == 0)
        #expect(writes.values.isEmpty)
    }

    @Test func enabledDiagnosticsWriteOffTheMainThread() async throws {
        let writes = DiagnosticWrites()
        let diagnostics = WorkspaceDiagnostics(
            scrollLoggingEnabled: true, flushDelay: .zero,
            write: { text, _ in writes.append(text) })
        diagnostics.recordScroll("event") { "report" }
        try await waitUntil { writes.values.count == 1 }
        #expect(writes.values.first?.0 == "report")
        #expect(writes.values.first?.1 == false)
    }

    @Test func cancelledDiagnosticsDoNotFlushAndCanBeStartedAgain() async throws {
        let writes = DiagnosticWrites()
        let diagnostics = WorkspaceDiagnostics(
            scrollLoggingEnabled: true, flushDelay: .milliseconds(25),
            write: { text, _ in writes.append(text) })
        diagnostics.recordScroll("cancelled") { "cancelled" }
        diagnostics.cancel()
        try await Task.sleep(for: .milliseconds(40))
        #expect(writes.values.isEmpty)
        diagnostics.recordScroll("next") { "next" }
        try await waitUntil { writes.values.count == 1 }
        #expect(writes.values.first?.0 == "next")
    }

    @Test func missingDiagnosticReportDoesNotBlockFutureFlushes() async throws {
        let writes = DiagnosticWrites()
        let diagnostics = WorkspaceDiagnostics(
            scrollLoggingEnabled: true, flushDelay: .zero,
            write: { text, _ in writes.append(text) })
        var reports = 0
        diagnostics.recordScroll("missing") {
            reports += 1
            return nil
        }
        try await waitUntil { reports == 1 }
        diagnostics.recordScroll("next") { "next" }
        try await waitUntil { writes.values.count == 1 }
        #expect(writes.values.first?.0 == "next")
    }
    @Test func cancelledQueuedDiagnosticWriteCannotOverwriteNewerReport() async throws {
        let writes = DiagnosticWrites()
        let releaseFirst = DispatchSemaphore(value: 0)
        let diagnostics = WorkspaceDiagnostics(
            scrollLoggingEnabled: true, flushDelay: .zero,
            write: { text, _ in
                writes.append(text)
                if text == "first" { _ = releaseFirst.wait(timeout: .now() + 2) }
            })
        diagnostics.recordScroll("first") { "first" }
        try await waitUntil { writes.values.count == 1 }
        diagnostics.cancel()
        diagnostics.recordScroll("cancelled") { "cancelled" }
        // Let this flush enqueue behind the blocked write, then cancel it.
        try await Task.sleep(for: .milliseconds(10))
        diagnostics.cancel()
        diagnostics.recordScroll("latest") { "latest" }
        try await Task.sleep(for: .milliseconds(10))
        releaseFirst.signal()
        try await waitUntil { writes.values.count == 2 }
        #expect(writes.values.map(\.0) == ["first", "latest"])
    }

}
