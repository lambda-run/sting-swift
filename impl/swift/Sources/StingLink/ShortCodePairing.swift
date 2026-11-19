import Foundation
import Network
import StingProtocol

private struct CodeHello: Codable {
    let version: Int
    let message: Data
}
private struct CodeChallenge: Codable {
    let message: Data
    let proof: Data
}
private struct CodeProof: Codable { let proof: Data }
private struct CodeCredentials: Codable { let ciphertext: Data }

public struct NearbyPairingMac: Identifiable, Hashable, Sendable {
    public let name: String
    public let endpoint: NWEndpoint
    public var id: String { name }
    public init(name: String, endpoint: NWEndpoint) {
        self.name = name
        self.endpoint = endpoint
    }
}

@MainActor
public final class NearbyPairingDiscovery {
    public static let serviceType = "_sting-pair._tcp"
    public var changed: (([NearbyPairingMac]) -> Void)?
    public var failed: ((String) -> Void)?
    private var browser: NWBrowser?
    private let type: String
    public init(serviceType: String = NearbyPairingDiscovery.serviceType) { type = serviceType }
    public func start() {
        stop()
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: parameters)
        self.browser = browser
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let devices = results.compactMap { result -> NearbyPairingMac? in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                return NearbyPairingMac(name: name, endpoint: result.endpoint)
            }.sorted { $0.name < $1.name }
            Task { @MainActor in self?.changed?(devices) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                Task { @MainActor in self?.failed?(error.localizedDescription) }
            }
        }
        browser.start(queue: .main)
    }
    public func stop() {
        browser?.cancel()
        browser = nil
    }
}

public enum ShortCodePairingClient {
    public static func pair(with mac: NearbyPairingMac, code input: String) async throws
        -> LinkPairing
    {
        let code = try ShortPairingCode(input)
        let exchange = try PairingPasswordExchange(
            role: .phone, code: code.value, service: mac.name)
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let channel = PairingChannel(connection: NWConnection(to: mac.endpoint, using: parameters))
        defer { channel.cancel() }
        try await channel.start()
        try await channel.send(
            JSONEncoder().encode(CodeHello(version: 1, message: exchange.message)))
        let challenge = try JSONDecoder().decode(
            CodeChallenge.self, from: try await channel.receive())
        let shared = try exchange.complete(peerMessage: challenge.message)
        let keys = PairingSessionKeys(
            shared: shared, phone: exchange.message, mac: challenge.message)
        guard keys.verify(challenge.proof, role: "mac") else {
            throw WorkspaceError.invalid(
                "The pairing code did not match. Check the current code on your Mac.")
        }
        try await channel.send(JSONEncoder().encode(CodeProof(proof: keys.confirmation("phone"))))
        let credentials = try JSONDecoder().decode(
            CodeCredentials.self, from: try await channel.receive())
        return try keys.open(credentials.ciphertext)
    }
}

@MainActor
public final class ShortCodePairingServer {
    public var changed: (() -> Void)?
    public private(set) var invitation: PairingCodeWindow?
    public private(set) var serviceName: String?
    private var listener: NWListener?
    private var ready: CheckedContinuation<UInt16, Error>?
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var channels: [UUID: PairingChannel] = [:]
    private var generation = UUID()
    private var expiry: Task<Void, Never>?
    public init() {}
    @discardableResult public func start(
        pairing: LinkPairing, displayName: String, localOnly: Bool = false,
        lifetime: TimeInterval = 300
    ) async throws -> UInt16 {
        stop()
        let name = String(displayName.prefix(44)) + " · " + String(UUID().uuidString.prefix(6))
        serviceName = name
        invitation = PairingCodeWindow(code: try ShortPairingCode.generate(), lifetime: lifetime)
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        if localOnly {
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        }
        let listener = try NWListener(using: parameters, on: .any)
        self.listener = listener
        if !localOnly {
            listener.service = NWListener.Service(
                name: name, type: NearbyPairingDiscovery.serviceType)
        }
        let generation = self.generation
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                self?.accept(connection, pairing: pairing, name: name, generation: generation)
            }
        }
        expiry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0, lifetime)))
            guard !Task.isCancelled, self?.generation == generation else { return }
            self?.stop()
            self?.changed?()
        }
        return try await withCheckedThrowingContinuation { continuation in
            ready = continuation
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, self.generation == generation else { return }
                    switch state {
                    case .ready:
                        let c = self.ready
                        self.ready = nil
                        c?.resume(returning: listener.port!.rawValue)
                        self.changed?()
                    case .failed(let error):
                        let c = self.ready
                        self.ready = nil
                        c?.resume(throwing: error)
                        self.stop()
                        self.changed?()
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
        }
    }
    private func accept(
        _ connection: NWConnection, pairing: LinkPairing, name: String, generation: UUID
    ) {
        guard generation == self.generation, var window = invitation, channels.count < 5 else {
            connection.cancel()
            return
        }
        do { try window.beginAttempt() } catch {
            connection.cancel()
            return
        }
        invitation = window
        changed?()
        let id = UUID(), channel = PairingChannel(connection: connection)
        channels[id] = channel
        tasks[id] = Task { @MainActor [weak self] in
            guard let self else {
                channel.cancel()
                return
            }
            defer {
                channel.cancel()
                self.channels[id] = nil
                self.tasks[id] = nil
            }
            do {
                try await channel.start()
                let hello = try JSONDecoder().decode(
                    CodeHello.self, from: try await channel.receive())
                guard hello.version == 1 else {
                    throw WorkspaceError.invalid("Unsupported code pairing version.")
                }
                let exchange = try PairingPasswordExchange(
                    role: .mac, code: window.code.value, service: name)
                let shared = try exchange.complete(peerMessage: hello.message)
                let keys = PairingSessionKeys(
                    shared: shared, phone: hello.message, mac: exchange.message)
                try await channel.send(
                    JSONEncoder().encode(
                        CodeChallenge(message: exchange.message, proof: keys.confirmation("mac"))))
                let proof = try JSONDecoder().decode(
                    CodeProof.self, from: try await channel.receive())
                guard keys.verify(proof.proof, role: "phone"), !Task.isCancelled,
                    generation == self.generation,
                    let current = self.invitation, !current.consumed, Date() < current.expiresAt
                else {
                    throw WorkspaceError.invalid("Code pairing was not authorized.")
                }
                self.invitation?.consume()
                // Reserve the invitation before suspension. Only this peer can receive it.
                self.listener?.cancel()
                self.listener = nil
                try await channel.send(
                    JSONEncoder().encode(CodeCredentials(ciphertext: keys.seal(pairing))))
                self.stop()
                self.changed?()
            } catch { self.changed?() }
        }
    }
    public func stop() {
        generation = UUID()
        expiry?.cancel()
        expiry = nil
        let c = ready
        ready = nil
        c?.resume(throwing: CancellationError())
        listener?.cancel()
        listener = nil
        invitation = nil
        serviceName = nil
        for channel in channels.values { channel.cancel() }
        channels.removeAll()
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }
}
