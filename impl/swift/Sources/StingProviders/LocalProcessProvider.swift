import Foundation

public enum ProcessEvent: Sendable {
    case started(Int32)
    case output(Data)
    case exited(Int32)
}

public protocol CommandProvider: Sendable {
    func execute(command: String, directory: String) -> AsyncThrowingStream<ProcessEvent, Error>
}

/// One owner for launch, cancellation and exit; no shared Process or manual locks.
private actor ProcessHandle {
    private var process: Process?
    private var cancelled = false
    private var exitStatus: Int32?
    private var waiters: [CheckedContinuation<Int32, Never>] = []
    func launch(command: String, directory: String, output: FileHandle) throws -> Int32 {
        guard !cancelled else { throw CancellationError() }
        let process=Process()
        process.executableURL=URL(fileURLWithPath:"/bin/zsh")
        process.arguments=["-c",command]
        process.currentDirectoryURL=URL(fileURLWithPath:directory)
        process.standardOutput=output; process.standardError=output
        process.standardInput=FileHandle.nullDevice
        process.terminationHandler = { [weak self] process in
            let status=process.terminationStatus
            Task { await self?.complete(status) }
        }
        self.process = process
        try process.run()
        return process.processIdentifier
    }
    private func complete(_ status:Int32) {
        exitStatus=status; process=nil
        for waiter in waiters { waiter.resume(returning:status) }; waiters.removeAll()
    }
    func waitForExit() async -> Int32 {
        if let exitStatus { return exitStatus }
        return await withCheckedContinuation { waiters.append($0) }
    }
    func cancel() {
        cancelled = true
        guard let process, process.isRunning else { return }
        process.terminate()
    }
}

public struct LocalProcessProvider: CommandProvider {
    public init() {}
    public func execute(command: String, directory: String) -> AsyncThrowingStream<ProcessEvent, Error> {
        let handle = ProcessHandle()
        return AsyncThrowingStream(bufferingPolicy: .bufferingOldest(256)) { continuation in
            let reader = Task.detached {
                let pipe = Pipe()
                do {
                    let pid=try await handle.launch(command:command,directory:directory,output:pipe.fileHandleForWriting)
                    try pipe.fileHandleForWriting.close()
                    continuation.yield(.started(pid))
                    // Backpressure: retry a dropped chunk rather than growing an unbounded queue.
                    while true {
                        let data = pipe.fileHandleForReading.availableData
                        if data.isEmpty { break }
                        var pending = true
                        while pending {
                            if Task.isCancelled { await handle.cancel(); throw CancellationError() }
                            switch continuation.yield(.output(data)) {
                            case .enqueued: pending = false
                            case .dropped: try await Task.sleep(for: .milliseconds(5))
                            case .terminated: await handle.cancel(); return
                            @unknown default: pending = false
                            }
                        }
                    }
                    let status=await handle.waitForExit()
                    while case .dropped = continuation.yield(.exited(status)) {
                        try await Task.sleep(for:.milliseconds(5))
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in Task { await handle.cancel() }; reader.cancel() }
        }
    }
}
