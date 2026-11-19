import Foundation
import Dispatch
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

private enum PipeLimits {
    static let readBytes = 64 * 1024
    static let queuedWriteBytes = 16 * 1024 * 1024
    static let queuedWrites = 64
    static let writeBytesPerEvent = 256 * 1024
    static let interruptedRetries = 8
    static let readerQueue = "run.lambda.sting.pipe.read"
    static let writerQueue = "run.lambda.sting.pipe.write"
}

public enum AsyncPipeError: Error, LocalizedError, Sendable, Equatable {
    case concurrentRead, writeQueueFull, closed, invalidLimit, frameTooLarge
    public var errorDescription: String? {
        switch self {
        case .concurrentRead: "A pipe already has a pending reader."
        case .writeQueueFull: "The pipe write queue is full."
        case .closed: "The pipe is closed."
        case .invalidLimit: "The pipe buffer limit must be positive."
        case .frameTooLarge: "The pipe frame exceeds its size limit."
        }
    }
}

private enum PipeDescriptor {
    static func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    static func copy(_ handle: FileHandle, writing: Bool) throws -> Int32 {
        let descriptor = dup(handle.fileDescriptor)
        guard descriptor >= 0 else { throw failure() }
        do {
            guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) >= 0 else { throw failure() }
            let flags = fcntl(descriptor, F_GETFL)
            guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) >= 0 else {
                throw failure()
            }
            #if canImport(Darwin)
                if writing, fcntl(descriptor, F_SETNOSIGPIPE, 1) < 0 { throw failure() }
            #endif
            return descriptor
        } catch {
            _ = close(descriptor)
            throw error
        }
    }
    static func writeWithoutSignal(_ descriptor: Int32, _ bytes: UnsafeRawPointer, _ count: Int)
        -> Int
    {
        #if canImport(Darwin)
            return Darwin.write(descriptor, bytes, count)
        #else
            // Linux pipes have no per-descriptor NOSIGPIPE flag. Block and consume only
            // a new SIGPIPE on this callback thread, preserving its previous mask.
            var blocked = sigset_t(), previous = sigset_t(), pending = sigset_t()
            sigemptyset(&blocked)
            sigaddset(&blocked, SIGPIPE)
            let maskError = pthread_sigmask(SIG_BLOCK, &blocked, &previous)
            guard maskError == 0 else {
                errno = maskError
                return -1
            }
            sigpending(&pending)
            let alreadyPending = sigismember(&pending, SIGPIPE) == 1
            #if canImport(Glibc)
                let result = Glibc.write(descriptor, bytes, count), savedError = errno
            #else
                let result = Musl.write(descriptor, bytes, count), savedError = errno
            #endif
            if result < 0, savedError == EPIPE, !alreadyPending {
                var wait = timespec(tv_sec: 0, tv_nsec: 0)
                _ = sigtimedwait(&blocked, nil, &wait)
            }
            _ = pthread_sigmask(SIG_SETMASK, &previous, nil)
            errno = savedError
            return result
        #endif
    }
}

/// A pull-driven reader: one bounded chunk in flight, no read-ahead mailbox.
/// Mutable descriptor/source state is confined to `queue`; this is the lowest
/// OS adapter, not a replacement for the actors owning processes and sessions.
public final class AsyncPipeReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: PipeLimits.readerQueue)
    private let descriptor: Int32
    private let chunkBytes: Int
    private var source: DispatchSourceRead?
    private var suspended = true
    private var closed = false
    private var terminalError: Error?
    private var waiter: CheckedContinuation<Data?, Error>?

    /// Owns a CLOEXEC duplicate. The shared open-file description becomes
    /// nonblocking; the caller should close or stop using its original handle.
    public init(_ handle: FileHandle, maximumChunkBytes: Int? = nil) throws {
        let limit = maximumChunkBytes ?? PipeLimits.readBytes
        guard limit > 0, limit <= PipeLimits.readBytes else { throw AsyncPipeError.invalidLimit }
        chunkBytes = limit
        descriptor = try PipeDescriptor.copy(handle, writing: false)
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        self.source = source
        source.setEventHandler { [weak self] in self?.ready() }
        let ownedDescriptor = descriptor
        source.setCancelHandler { _ = close(ownedDescriptor) }
    }

    deinit {
        // Queued operations retain self; no queue-owned mutation is in flight here.
        if suspended { source?.resume() }
        source?.cancel()
    }

    public func read() async throws -> Data? {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                queue.async { self.install(continuation) }
            }
        } onCancel: {
            self.cancel()
        }
    }

    public func cancel() { queue.async { self.finish(CancellationError()) } }

    private func install(_ continuation: CheckedContinuation<Data?, Error>) {
        guard !closed else {
            if let terminalError {
                continuation.resume(throwing: terminalError)
            } else {
                continuation.resume(returning: nil)
            }
            return
        }
        guard waiter == nil else {
            continuation.resume(throwing: AsyncPipeError.concurrentRead)
            return
        }
        waiter = continuation
        if suspended {
            suspended = false
            source?.resume()
        }
    }

    private func ready() {
        guard !closed, waiter != nil else { return }
        var data = Data(count: chunkBytes)
        for _ in 0..<PipeLimits.interruptedRetries {
            let count = data.withUnsafeMutableBytes { bytes in
                #if canImport(Darwin)
                    Darwin.read(descriptor, bytes.baseAddress!, bytes.count)
                #elseif canImport(Glibc)
                    Glibc.read(descriptor, bytes.baseAddress!, bytes.count)
                #else
                    Musl.read(descriptor, bytes.baseAddress!, bytes.count)
                #endif
            }
            if count > 0 {
                data.count = count
                source?.suspend()
                suspended = true
                let current = waiter
                waiter = nil
                current?.resume(returning: data)
                return
            }
            if count == 0 {
                finish(nil)
                return
            }
            if errno == EINTR { continue }
            if errno == EAGAIN || errno == EWOULDBLOCK { return }
            finish(PipeDescriptor.failure())
            return
        }
    }

    private func finish(_ error: Error?) {
        guard !closed else { return }
        closed = true
        terminalError = error
        if suspended {
            suspended = false
            source?.resume()
        }
        source?.cancel()
        source = nil
        let current = waiter
        waiter = nil
        if let error { current?.resume(throwing: error) } else { current?.resume(returning: nil) }
    }
}

/// FIFO nonblocking writes. Backpressure is bounded by bytes and request count;
/// overload fails explicitly. Cancelling a write closes the channel so
/// a partially written protocol frame cannot be followed by another frame.
public final class AsyncPipeWriter: @unchecked Sendable {
    private struct Request {
        let data: Data
        var offset = 0
        let continuation: CheckedContinuation<Void, Error>
    }
    private let queue = DispatchQueue(label: PipeLimits.writerQueue)
    private let descriptor: Int32
    private let maximumQueuedBytes: Int
    private var source: DispatchSourceWrite?
    private var suspended = true
    private var closed = false
    private var terminalError: Error = AsyncPipeError.closed
    private var pending: [Request] = []
    private var queuedBytes = 0

    /// Owns a CLOEXEC duplicate. The caller retains ownership of its original
    /// handle, but must not use it for blocking writes after this initializer.
    public init(_ handle: FileHandle, maximumQueuedBytes: Int? = nil) throws {
        let limit = maximumQueuedBytes ?? PipeLimits.queuedWriteBytes
        guard limit > 0, limit <= PipeLimits.queuedWriteBytes else {
            throw AsyncPipeError.invalidLimit
        }
        self.maximumQueuedBytes = limit
        descriptor = try PipeDescriptor.copy(handle, writing: true)
        let source = DispatchSource.makeWriteSource(fileDescriptor: descriptor, queue: queue)
        self.source = source
        source.setEventHandler { [weak self] in self?.ready() }
        let ownedDescriptor = descriptor
        source.setCancelHandler { _ = close(ownedDescriptor) }
    }

    deinit {
        if suspended { source?.resume() }
        source?.cancel()
    }

    public func write(_ data: Data) async throws {
        guard !data.isEmpty else {
            try Task.checkCancellation()
            return
        }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, Error>) in
                queue.async { self.install(Request(data: data, continuation: continuation)) }
            }
        } onCancel: {
            self.cancel()
        }
    }

    public func cancel() { queue.async { self.finish(CancellationError()) } }

    private func install(_ request: Request) {
        guard !closed else {
            request.continuation.resume(throwing: terminalError)
            return
        }
        guard pending.count < PipeLimits.queuedWrites,
            request.data.count <= maximumQueuedBytes - queuedBytes
        else {
            request.continuation.resume(throwing: AsyncPipeError.writeQueueFull)
            return
        }
        queuedBytes += request.data.count
        pending.append(request)
        if suspended {
            suspended = false
            source?.resume()
        }
    }

    private func ready() {
        guard !closed else { return }
        var budget = PipeLimits.writeBytesPerEvent, interruptions = 0
        while !pending.isEmpty, budget > 0 {
            let request = pending[0]
            let count = request.data.withUnsafeBytes { bytes in
                PipeDescriptor.writeWithoutSignal(
                    descriptor, bytes.baseAddress!.advanced(by: request.offset),
                    min(budget, bytes.count - request.offset))
            }
            if count > 0 {
                budget -= count
                pending[0].offset += count
                if pending[0].offset == request.data.count {
                    pending.removeFirst()
                    queuedBytes -= request.data.count
                    request.continuation.resume()
                }
                continue
            }
            if count < 0, errno == EINTR {
                interruptions += 1
                if interruptions < PipeLimits.interruptedRetries { continue }
                return
            }
            if count < 0, errno == EAGAIN || errno == EWOULDBLOCK { return }
            finish(count == 0 ? POSIXError(.EIO) : PipeDescriptor.failure())
            return
        }
        if pending.isEmpty {
            source?.suspend()
            suspended = true
        }
    }

    private func finish(_ error: Error) {
        guard !closed else { return }
        closed = true
        terminalError = error
        if suspended {
            suspended = false
            source?.resume()
        }
        source?.cancel()
        source = nil
        let requests = pending
        pending.removeAll()
        queuedBytes = 0
        for request in requests { request.continuation.resume(throwing: error) }
    }
}
