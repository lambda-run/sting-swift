import Foundation
import Network
import StingProtocol

/// Serial callback ownership, bounded frames and a total handshake deadline.
/// Public-key PAKE messages and authenticated ciphertext are the only payloads.
final class PairingChannel: @unchecked Sendable {
    private let queue = DispatchQueue(label: "sting.code-pairing.channel")
    private let connection: NWConnection
    private var closed = false
    private var ready: CheckedContinuation<Void, Error>?
    private var reader: CheckedContinuation<Data, Error>?
    private var writer: CheckedContinuation<Void, Error>?
    init(connection: NWConnection) { self.connection = connection }
    func start() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, Error>) in
                queue.async { [self] in
                    guard !closed else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    ready = continuation
                    connection.stateUpdateHandler = { [self] state in
                        switch state {
                        case .ready:
                            let c = ready
                            ready = nil
                            c?.resume()
                        case .failed(let error): close(error)
                        case .cancelled: close(CancellationError())
                        default: break
                        }
                    }
                    connection.start(queue: queue)
                    queue.asyncAfter(deadline: .now() + 20) { [weak self] in
                        self?.close(
                            WorkspaceError.invalid(
                                "Code pairing timed out. Try again while both devices are nearby."))
                    }
                }
            }
        } onCancel: {
            self.cancel()
        }
    }
    func send(_ data: Data) async throws {
        guard data.count <= 4096 else {
            throw WorkspaceError.invalid("Pairing message exceeded its size limit.")
        }
        let frame = try LinkFrame.encode(data)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, Error>) in
                queue.async { [self] in
                    guard !closed, writer == nil else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    writer = continuation
                    connection.send(
                        content: frame,
                        completion: .contentProcessed { [self] error in
                            if let error {
                                close(error)
                                return
                            }
                            let c = writer
                            writer = nil
                            c?.resume()
                        })
                }
            }
        } onCancel: {
            self.cancel()
        }
    }
    func receive() async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Data, Error>) in
                queue.async { [self] in
                    guard !closed, reader == nil else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    reader = continuation
                    FrameReader(connection: connection, queue: queue, maximumBytes: 4096).receive {
                        [self] result in
                        let c = reader
                        reader = nil
                        c?.resume(with: result)
                        if case .failure(let error) = result { close(error) }
                    }
                }
            }
        } onCancel: {
            self.cancel()
        }
    }
    func cancel() { queue.async { self.close(CancellationError()) } }
    private func close(_ error: Error) {
        guard !closed else { return }
        closed = true
        let r = ready, w = writer, d = reader
        ready = nil
        writer = nil
        reader = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        r?.resume(throwing: error)
        w?.resume(throwing: error)
        d?.resume(throwing: error)
    }
}
