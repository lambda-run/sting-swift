import Foundation
import Network
import StingProtocol

enum LinkFrame {
    static let maximumBytes = 8 * 1024 * 1024
    static func encode(_ data: Data) throws -> Data {
        guard data.count <= maximumBytes else {
            throw WorkspaceError.invalid("Workspace reply is too large for the phone connection.")
        }
        var length = UInt32(data.count).bigEndian
        return withUnsafeBytes(of: &length) { Data($0) } + data
    }
}

/// All mutable connection state is confined to this private serial queue.
final class FrameReader: @unchecked Sendable {
    let connection: NWConnection
    let queue: DispatchQueue
    private let maximumBytes: Int
    private var buffer = Data()
    private var length: Int?
    init(connection: NWConnection, queue: DispatchQueue, maximumBytes: Int = LinkFrame.maximumBytes)
    {
        self.connection = connection
        self.queue = queue
        self.maximumBytes = maximumBytes
    }
    func receive(_ completion: @escaping @Sendable (Result<Data, Error>) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [self] data, _, complete, error in
            if let error {
                completion(.failure(error))
                return
            }
            if let data { buffer.append(data) }
            if length == nil, buffer.count >= 4 {
                length = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
                buffer.removeFirst(4)
                guard let length, length > 0, length <= maximumBytes else {
                    completion(.failure(WorkspaceError.invalid("Invalid workspace frame size.")))
                    return
                }
            }
            if let length, buffer.count >= length {
                guard buffer.count == length else {
                    completion(.failure(WorkspaceError.invalid("Unexpected workspace frame data.")))
                    return
                }
                completion(.success(buffer))
                return
            }
            if complete {
                completion(.failure(WorkspaceError.invalid("The Mac connection closed.")))
                return
            }
            receive(completion)
        }
    }
}

/// Routes race only to establish authenticated TLS. Exactly one winning route
/// receives the request, so failover can never duplicate a create/send mutation.
public final class LinkExchange: Sendable {
    private let pairing: LinkPairing
    public init(pairing: LinkPairing) { self.pairing = pairing }
    public func request(_ data: Data, timeout: TimeInterval = 15) async throws -> Data {
        let frame = try LinkFrame.encode(data), deadline = Date().addingTimeInterval(timeout)
        let candidates = pairing.connectionEndpoints
        let winner = try await withThrowingTaskGroup(of: Result<LinkConnectionAttempt, Error>.self)
        { group in
            for endpoint in candidates {
                group.addTask { [pairing] in
                    let parameters = pairing.parameters
                    #if DEBUG
                        // Isolate the wireless path while a development cable remains
                        // attached. Normal builds always keep automatic route selection.
                        if ProcessInfo.processInfo.environment["STING_LINK_WIFI_ONLY"] == "1" {
                            parameters.requiredInterfaceType = .wifi
                        }
                    #endif
                    let attempt = LinkConnectionAttempt(endpoint: endpoint, parameters: parameters)
                    do {
                        try await attempt.connect(timeout: min(5, max(0.1, timeout)))
                        return .success(attempt)
                    } catch {
                        attempt.cancel()
                        return .failure(error)
                    }
                }
            }
            var failure: Error?
            while let result = try await group.next() {
                switch result {
                case .success(let connection):
                    group.cancelAll()
                    return connection
                case .failure(let error):
                    if ((error as? LinkConnectionFailure)?.kind.rawValue ?? 0)
                        >= ((failure as? LinkConnectionFailure)?.kind.rawValue ?? -1)
                    {
                        failure = error
                    }
                }
            }
            try Task.checkCancellation()
            throw failure ?? LinkConnectionFailure.timedOut
        }
        defer { winner.cancel() }
        try Task.checkCancellation()
        return try await winner.exchange(frame, timeout: max(0.1, deadline.timeIntervalSinceNow))
    }
}

private final class LinkConnectionAttempt: @unchecked Sendable {
    private let queue = DispatchQueue(label: "sting.link.attempt")
    private let connection: NWConnection
    private var connecting: CheckedContinuation<Void, Error>?
    private var response: CheckedContinuation<Data, Error>?
    private var finished = false
    private var waiting: LinkConnectionFailure?
    init(endpoint: NWEndpoint, parameters: NWParameters) {
        connection = NWConnection(to: endpoint, using: parameters)
    }
    func connect(timeout: TimeInterval) async throws {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, Error>) in
                queue.async { [self] in
                    guard !finished else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    connecting = continuation
                    connection.stateUpdateHandler = { [self] state in
                        #if DEBUG
                            if ProcessInfo.processInfo.environment["STING_LINK_DIAGNOSTICS"] == "1"
                            {
                                print("Sting link route \(connection.endpoint): \(state)")
                            }
                        #endif
                        switch state {
                        case .ready:
                            let c = connecting
                            connecting = nil
                            c?.resume()
                        case .waiting(let error):
                            waiting = LinkConnectionFailure.network(
                                error, path: connection.currentPath)
                            if waiting?.kind == .permission { fail(waiting!) }
                        case .failed(let error):
                            fail(LinkConnectionFailure.network(error, path: connection.currentPath))
                        case .cancelled: fail(CancellationError())
                        default: break
                        }
                    }
                    #if DEBUG
                        connection.pathUpdateHandler = { path in
                            if ProcessInfo.processInfo.environment["STING_LINK_DIAGNOSTICS"] == "1"
                            {
                                print(
                                    "Sting link path: \(path.status), wifi=\(path.usesInterfaceType(.wifi)), cellular=\(path.usesInterfaceType(.cellular)), reason=\(path.unsatisfiedReason)"
                                )
                            }
                        }
                    #endif
                    connection.start(queue: queue)
                    queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                        guard let self, self.connecting != nil else { return }
                        self.fail(self.waiting ?? LinkConnectionFailure.timedOut)
                    }
                }
            }
        } onCancel: {
            self.cancel()
        }
    }
    func exchange(_ frame: Data, timeout: TimeInterval) async throws -> Data {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    guard !finished else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    response = continuation
                    connection.send(
                        content: frame,
                        completion: .contentProcessed { [self] error in
                            if let error {
                                fail(
                                    LinkConnectionFailure.network(
                                        error, path: connection.currentPath))
                                return
                            }
                            FrameReader(connection: connection, queue: queue).receive {
                                [self] result in
                                guard !finished else { return }
                                let c = response
                                response = nil
                                finish()
                                c?.resume(with: result)
                            }
                        })
                    queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                        self?.fail(
                            LinkConnectionFailure(
                                kind: .timeout,
                                detail:
                                    "The Mac did not finish the request. It may have been accepted; check the workspace before sending it again."
                            ))
                    }
                }
            }
        } onCancel: {
            self.cancel()
        }
    }
    func cancel() { queue.async { self.fail(CancellationError()) } }
    private func fail(_ error: Error) {
        guard !finished else { return }
        let c = connecting, r = response
        connecting = nil
        response = nil
        finish()
        c?.resume(throwing: error)
        r?.resume(throwing: error)
    }
    private func finish() {
        finished = true
        connection.stateUpdateHandler = nil
        connection.cancel()
    }
}

@MainActor
public final class WorkspaceLinkServer {
    public typealias Handler = @Sendable (WireRequest) async -> LinkReply
    private var listener: NWListener?
    private var peers: [UUID: NWConnection] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var starting: CheckedContinuation<UInt16, Error>?
    private var generation = UUID()
    public private(set) var port: UInt16?
    public init() {}
    public func start(
        pairing: LinkPairing, localOnly: Bool = false, preferredPort: UInt16? = nil,
        handler: @escaping Handler
    ) async throws -> UInt16 {
        stop()
        let parameters = pairing.parameters
        if localOnly {
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        }
        let listener = try NWListener(
            using: parameters, on: preferredPort.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any)
        self.listener = listener
        if !localOnly {
            listener.service = NWListener.Service(name: pairing.name, type: LinkPairing.serviceType)
        }
        let generation = self.generation
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection, generation: generation, handler: handler)
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            starting = continuation
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, self.generation == generation else { return }
                    switch state {
                    case .ready:
                        guard let port = listener.port?.rawValue else {
                            self.stop()
                            return
                        }
                        self.port = port
                        self.starting?.resume(returning: port)
                        self.starting = nil
                    case .failed(let error):
                        self.starting?.resume(throwing: error)
                        self.starting = nil
                        self.stop()
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
        }
    }
    private func accept(_ connection: NWConnection, generation: UUID, handler: @escaping Handler) {
        guard self.generation == generation, listener != nil, peers.count < 8 else {
            connection.cancel()
            return
        }
        let id = UUID()
        peers[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready:
                    FrameReader(connection: connection, queue: .main).receive { result in
                        Task { @MainActor in
                            guard let self, self.generation == generation else {
                                connection.cancel()
                                return
                            }
                            switch result {
                            case .failure: self.remove(id)
                            case .success(let data):
                                self.tasks[id] = Task { @MainActor [self] in
                                    defer { self.tasks[id] = nil }
                                    do {
                                        let request = try WireCodec.decoder().decode(
                                            WireRequest.self, from: data)
                                        let reply = await handler(request)
                                        guard !Task.isCancelled, self.generation == generation
                                        else { return }
                                        let encoded = try LinkFrame.encode(
                                            WireCodec.encoder().encode(reply))
                                        connection.send(
                                            content: encoded,
                                            completion: .contentProcessed { [weak self] _ in
                                                Task { @MainActor in self?.remove(id) }
                                            })
                                    } catch { self.remove(id) }
                                }
                            }
                        }
                    }
                case .failed, .cancelled: self?.remove(id)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            self?.remove(id)
        }
    }
    private func remove(_ id: UUID) {
        peers.removeValue(forKey: id)?.cancel()
        tasks.removeValue(forKey: id)?.cancel()
    }
    public func stop() {
        generation = UUID()
        starting?.resume(throwing: CancellationError())
        starting = nil
        listener?.cancel()
        listener = nil
        port = nil
        for connection in peers.values { connection.cancel() }
        peers.removeAll()
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }
}
