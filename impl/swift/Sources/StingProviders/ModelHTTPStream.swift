import Foundation
import StingProtocol
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

enum ModelHTTP {
    static let post = "POST"
    static let contentType = "Content-Type"
    static let json = "application/json"
    static let requestID = "x-request-id"
    static let eventDataPrefix = "data:"
    static let redacted = "[redacted]"
}

private enum HTTPStreamDiagnostic {
    static let lineTooLarge = "Model event line exceeds 1 MiB"
    static let bufferFull = "Model response exceeded the streaming buffer"
    static let responseTooLarge = "Model response exceeds 16 MiB"
}

/// Incremental, bounded line framing, including UTF-8 split across transport chunks.
struct SSELineBuffer {
    private var buffer = Data()
    private static let maximumLineBytes = 1_048_576
    private var scanned = 0
    mutating func append(_ bytes: Data) throws -> [String] {
        buffer.append(bytes)
        var lines: [String] = []
        while let newline = buffer[buffer.index(buffer.startIndex, offsetBy: scanned)...]
            .firstIndex(of: 10)
        {
            guard buffer.distance(from: buffer.startIndex, to: newline) <= Self.maximumLineBytes
            else {
                throw WorkspaceError.invalid(HTTPStreamDiagnostic.lineTooLarge)
            }
            var line = buffer[..<newline]
            if line.last == 13 { line = line.dropLast() }
            lines.append(String(decoding: line, as: UTF8.self))
            buffer.removeSubrange(...newline)
            scanned = 0
        }
        scanned = buffer.count
        guard buffer.count <= Self.maximumLineBytes else {
            throw WorkspaceError.invalid(HTTPStreamDiagnostic.lineTooLarge)
        }
        return lines
    }
    mutating func finish() -> String? {
        defer {
            buffer.removeAll()
            scanned = 0
        }
        return buffer.isEmpty ? nil : String(decoding: buffer, as: UTF8.self)
    }
}

enum ModelRedirectPolicy {
    static func allows(from original: URL?, to next: URL?) -> Bool {
        guard let original, let next, next.user == nil, next.password == nil,
            let scheme = original.scheme?.lowercased(), ["https", "http"].contains(scheme),
            next.scheme?.lowercased() == scheme,
            original.host?.lowercased() == next.host?.lowercased()
        else { return false }
        let defaultPort = scheme == "https" ? 443 : 80
        return (original.port ?? defaultPort) == (next.port ?? defaultPort)
    }
}

/// Both platforms share transport limits and redirect policy.
/// Delegate callbacks are serial; the lock protects cancellation from other threads.
final class ModelHTTPStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case response(URLResponse)
        case data(Data)
    }
    let events: AsyncThrowingStream<Event, Error>
    private let continuation: AsyncThrowingStream<Event, Error>.Continuation
    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var receivedBytes = 0

    init(request: URLRequest, configuration: URLSessionConfiguration) {
        (events, continuation) = AsyncThrowingStream.makeStream(
            bufferingPolicy: .bufferingOldest(128))
        super.init()
        continuation.onTermination = { [weak self] _ in self?.cancel() }
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(
            configuration: configuration, delegate: self, delegateQueue: queue)
        let task = session.dataTask(with: request)
        self.session = session
        self.task = task
        task.resume()
    }
    func cancel() {
        lock.lock()
        let session = self.session
        self.session = nil
        self.task = nil
        lock.unlock()
        session?.invalidateAndCancel()
    }
    private func emit(_ event: Event) {
        switch continuation.yield(event) {
        case .enqueued: break
        case .dropped:
            continuation.finish(
                throwing: WorkspaceError.invalid(HTTPStreamDiagnostic.bufferFull)
            )
            cancel()
        case .terminated: cancel()
        @unknown default: cancel()
        }
    }
    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        emit(.response(response))
        completionHandler(.allow)
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Do not carry Authorization or provider-specific API-key headers to another origin.
        completionHandler(
            ModelRedirectPolicy.allows(from: task.originalRequest?.url, to: request.url)
                ? request : nil)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= 16 * 1024 * 1024 - receivedBytes else {
            continuation.finish(
                throwing: WorkspaceError.invalid(HTTPStreamDiagnostic.responseTooLarge))
            cancel()
            return
        }
        receivedBytes += data.count
        emit(.data(data))
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?
    ) {
        if let error { continuation.finish(throwing: error) } else { continuation.finish() }
        session.finishTasksAndInvalidate()
    }
}
