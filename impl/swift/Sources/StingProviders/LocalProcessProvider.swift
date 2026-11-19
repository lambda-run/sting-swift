import Foundation
import StingProtocol

public enum ProcessEvent: Sendable {
    case started(Int32)
    case output(Data)
    case exited(Int32)
}

public protocol CommandProvider: Sendable {
    func execute(command: String, directory: String) -> AsyncThrowingStream<ProcessEvent, Error>
    func waitForCancellation() async
}
public extension CommandProvider { func waitForCancellation() async {} }

/// onTermination is synchronous; register cleanup before returning control to
/// the consumer so it can join cancellation before allowing the daemon to exit.
private final class CancellationDrain: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [UUID: Task<Void, Never>] = [:]
    func begin(_ cleanup: @escaping @Sendable () async -> Void) {
        let id = UUID()
        lock.lock()
        tasks[id] = Task {
            await cleanup()
            remove(id)
        }
        lock.unlock()
    }
    private func remove(_ id: UUID) {
        lock.lock()
        tasks.removeValue(forKey: id)
        lock.unlock()
    }
    private func snapshot() -> [Task<Void, Never>] {
        lock.lock()
        defer { lock.unlock() }
        return Array(tasks.values)
    }
    func wait() async { for task in snapshot() { await task.value } }
}

/// One owner for launch, cancellation and exit; no shared Process or manual locks.
private actor ProcessHandle {
    private var process: Process?
    private var termination: ProcessTermination?
    private var cleanup: Task<Void, Never>?
    private var cancelled = false
    private var exitStatus: Int32?
    private var waiters: [CheckedContinuation<Int32, Never>] = []
    func launch(command: String, directory: String, output: FileHandle) throws -> Int32 {
        guard !cancelled else { throw CancellationError() }
        let process = Process()
        let find = ReadOnlyFindCommand.parse(command)
        if let find {
            // Never evaluate an auto-approved search in a mutable shell.
            process.executableURL = URL(fileURLWithPath: "/usr/bin/find")
            process.arguments = find.arguments
            process.environment = ["PATH": "/usr/bin:/bin", "LANG": "C", "LC_ALL": "C"]
        } else {
            #if os(macOS)
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            #else
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
            #endif
            process.arguments = ["-c", command]
        }
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        process.standardOutput = output
        process.standardError = find?.discardsErrors == true ? FileHandle.nullDevice : output
        process.standardInput = FileHandle.nullDevice
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            Task { await self?.complete(status) }
        }
        self.process = process
        try process.run()
        termination = ProcessTermination(pid: process.processIdentifier)
        return process.processIdentifier
    }
    private func complete(_ status: Int32) {
        exitStatus = status
        process = nil
        for waiter in waiters { waiter.resume(returning: status) }
        waiters.removeAll()
    }
    func waitForExit() async -> Int32 {
        if let exitStatus { return exitStatus }
        return await withCheckedContinuation { waiters.append($0) }
    }
    func cancel() async {
        if let cleanup {
            await cleanup.value
            return
        }
        cancelled = true
        guard let termination else { return }
        self.termination = nil
        let cleanup = Task { await termination.stop() }
        self.cleanup = cleanup
        await cleanup.value
    }
}

public struct LocalProcessProvider: CommandProvider {
    private static let eventCapacity = 256
    private static let backpressureDelay: Duration = .milliseconds(5)
    private let cancellations = CancellationDrain()
    public init() {}
    public func waitForCancellation() async { await cancellations.wait() }
    public func execute(command: String, directory: String) -> AsyncThrowingStream<
        ProcessEvent, Error
    > {
        let handle = ProcessHandle()
        return AsyncThrowingStream(bufferingPolicy: .bufferingOldest(Self.eventCapacity)) {
            continuation in
            let pipe = Pipe()
            do {
                let channel = try AsyncPipeReader(pipe.fileHandleForReading)
                try pipe.fileHandleForReading.close()
                let reader = Task {
                    defer {
                        channel.cancel()
                        try? pipe.fileHandleForWriting.close()
                    }
                    do {
                        try Task.checkCancellation()
                        let pid = try await handle.launch(
                            command: command, directory: directory,
                            output: pipe.fileHandleForWriting)
                        try pipe.fileHandleForWriting.close()
                        try await Self.emit(.started(pid), into: continuation)
                        while let data = try await channel.read() {
                            // Do not ask the descriptor for more bytes until the
                            // bounded event stream accepts this entire chunk.
                            try await Self.emit(.output(data), into: continuation)
                        }
                        let status = await handle.waitForExit()
                        try await Self.emit(.exited(status), into: continuation)
                        continuation.finish()
                    } catch {
                        await handle.cancel()
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { @Sendable reason in
                    channel.cancel()
                    reader.cancel()
                    if case .cancelled = reason { cancellations.begin { await handle.cancel() } }
                }
            } catch {
                try? pipe.fileHandleForReading.close()
                try? pipe.fileHandleForWriting.close()
                continuation.finish(throwing: error)
            }
        }
    }
    private static func emit(
        _ event: ProcessEvent,
        into continuation: AsyncThrowingStream<ProcessEvent, Error>.Continuation
    ) async throws {
        while true {
            try Task.checkCancellation()
            switch continuation.yield(event) {
            case .enqueued: return
            case .dropped: try await Task.sleep(for: Self.backpressureDelay)
            case .terminated: throw CancellationError()
            @unknown default: throw CancellationError()
            }
        }
    }
}
