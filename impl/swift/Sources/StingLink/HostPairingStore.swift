import Foundation
import Security
import StingProtocol

public struct HostPairingState: Codable, Sendable, Equatable {
    public var pairing: LinkPairing
    public var enabled: Bool
    public init(pairing: LinkPairing, enabled: Bool) {
        self.pairing = pairing
        self.enabled = enabled
    }
}

public protocol HostPairingStateStorage: Sendable {
    func load() throws -> HostPairingState?
    func save(_ state: HostPairingState) throws
    func remove() throws
}

private struct HostPairingKeychain: HostPairingStateStorage {
    let record: PairingKeychainRecord<HostPairingState>
    func load() throws -> HostPairingState? { try record.load() }
    func save(_ state: HostPairingState) throws { try record.save(state) }
    func remove() throws { try record.remove() }
}

/// A workspace keeps its identity and key across launches. Explicit pause is
/// persisted separately from revocation; quitting never changes this record.
public actor HostPairingStore {
    private let storage: any HostPairingStateStorage
    public init(workspaceID: String) {
        storage = HostPairingKeychain(
            record: PairingKeychainRecord(
                service: "run.lambda.sting.host-pairing", account: workspaceID))
    }
    public init(storage: any HostPairingStateStorage) { self.storage = storage }
    public func savedState() throws -> HostPairingState? { try storage.load() }
    public func enabledPairing() throws -> LinkPairing? {
        guard let state = try storage.load(), state.enabled else { return nil }
        return state.pairing
    }
    public func enable() throws -> LinkPairing {
        var state =
            try storage.load()
            ?? HostPairingState(
                pairing: LinkPairing.fresh(name: "Sting-" + UUID().uuidString.prefix(8)),
                enabled: false)
        state.enabled = true
        try storage.save(state)
        return state.pairing
    }
    public func updateEndpoints(for pairing: LinkPairing, endpoints: [LinkEndpoint]) throws
        -> LinkPairing
    {
        guard var state = try storage.load(), state.pairing.name == pairing.name,
            state.pairing.key == pairing.key
        else {
            throw WorkspaceError.invalid("The saved pairing changed. Reopen phone sharing.")
        }
        state.pairing = try state.pairing.withEndpoints(endpoints)
        try storage.save(state)
        return state.pairing
    }
    public func pause() throws {
        guard var state = try storage.load() else { return }
        state.enabled = false
        try storage.save(state)
    }
    public func forget() throws { try storage.remove() }
}

public struct ShortPairingCode: Sendable, Equatable {
    public let value: String
    public var formatted: String { String(value.prefix(4)) + " " + String(value.suffix(4)) }
    public init(_ input: String) throws {
        let text = input.filter { $0 != " " && $0 != "-" }
        guard text.utf8.count == 8, text.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else {
            throw WorkspaceError.invalid("Enter the eight-digit code shown on your Mac.")
        }
        value = text
    }
    public static func generate() throws -> Self {
        var random: UInt32 = 0
        repeat {
            guard
                SecRandomCopyBytes(kSecRandomDefault, MemoryLayout<UInt32>.size, &random)
                    == errSecSuccess
            else {
                throw WorkspaceError.invalid("Could not create a pairing code.")
            }
        } while random >= 4_200_000_000
        return try Self(String(format: "%08u", random % 100_000_000))
    }
}

public struct PairingCodeWindow: Sendable {
    public let code: ShortPairingCode
    public let expiresAt: Date
    public private(set) var remainingAttempts: Int
    public private(set) var consumed = false
    public init(
        code: ShortPairingCode, now: Date = Date(), lifetime: TimeInterval = 300, attempts: Int = 5
    ) {
        self.code = code
        expiresAt = now.addingTimeInterval(lifetime)
        remainingAttempts = max(0, attempts)
    }
    public mutating func beginAttempt(now: Date = Date()) throws {
        guard !consumed, now < expiresAt, remainingAttempts > 0 else {
            throw WorkspaceError.invalid(
                "This pairing code expired or reached its attempt limit. Generate a new code on your Mac."
            )
        }
        remainingAttempts -= 1
    }
    public mutating func consume() { consumed = true }
    public var available: Bool { !consumed && Date() < expiresAt && remainingAttempts > 0 }
}
