import Foundation
import CryptoKit
import CCryptoBoringSSL
import StingProtocol

/// The pinned Swift Crypto package supplies BoringSSL's SPAKE2 implementation.
/// Only the adapter and key-confirmation/encryption envelope live here.
final class PairingPasswordExchange {
    enum Role { case phone, mac }
    private let context: OpaquePointer
    private(set) var message = Data()
    init(role: Role, code: String, service: String) throws {
        let phone = Data(("sting-code-v1/phone/" + service).utf8)
        let mac = Data(("sting-code-v1/mac/" + service).utf8)
        let local = role == .phone ? phone : mac, remote = role == .phone ? mac : phone
        guard
            let context = local.withUnsafeBytes({ local in
                remote.withUnsafeBytes { remote in
                    CCryptoBoringSSL_SPAKE2_CTX_new(
                        role == .phone ? spake2_role_alice : spake2_role_bob,
                        local.bindMemory(to: UInt8.self).baseAddress, local.count,
                        remote.bindMemory(to: UInt8.self).baseAddress, remote.count)
                }
            })
        else { throw WorkspaceError.invalid("Could not begin secure code pairing.") }
        self.context = context
        var output = [UInt8](repeating: 0, count: 32), count = 0
        let password = Data(code.utf8)
        let success = password.withUnsafeBytes { bytes in
            CCryptoBoringSSL_SPAKE2_generate_msg(
                context, &output, &count, output.count,
                bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
        }
        guard success == 1 else {
            throw WorkspaceError.invalid("Could not begin secure code pairing.")
        }
        message = Data(output.prefix(count))
    }
    deinit { CCryptoBoringSSL_SPAKE2_CTX_free(context) }
    func complete(peerMessage: Data) throws -> Data {
        guard peerMessage.count == 32 else {
            throw WorkspaceError.invalid("Invalid pairing response.")
        }
        var output = [UInt8](repeating: 0, count: 64), count = 0
        let success = peerMessage.withUnsafeBytes { bytes in
            CCryptoBoringSSL_SPAKE2_process_msg(
                context, &output, &count, output.count,
                bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
        }
        guard success == 1 else { throw WorkspaceError.invalid("Invalid pairing response.") }
        return Data(output.prefix(count))
    }
}

struct PairingSessionKeys {
    let proof: SymmetricKey
    let encryption: SymmetricKey
    let transcript: Data
    init(shared: Data, phone: Data, mac: Data) {
        transcript = Data(SHA256.hash(data: phone + mac))
        let root = SymmetricKey(data: shared)
        proof = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: root, salt: transcript, info: Data("sting-code-v1/proof".utf8),
            outputByteCount: 32)
        encryption = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: root, salt: transcript, info: Data("sting-code-v1/encryption".utf8),
            outputByteCount: 32)
    }
    func confirmation(_ role: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(role.utf8) + transcript, using: proof))
    }
    func verify(_ value: Data, role: String) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(
            value, authenticating: Data(role.utf8) + transcript, using: proof)
    }
    func seal(_ pairing: LinkPairing) throws -> Data {
        let data = try JSONEncoder().encode(pairing)
        return try AES.GCM.seal(data, using: encryption, authenticating: transcript).combined!
    }
    func open(_ data: Data) throws -> LinkPairing {
        let plaintext = try AES.GCM.open(
            AES.GCM.SealedBox(combined: data), using: encryption, authenticating: transcript)
        let pairing = try JSONDecoder().decode(LinkPairing.self, from: plaintext)
        return try LinkPairing(
            name: pairing.name, key: pairing.key, host: pairing.host, port: pairing.port,
            endpoints: pairing.endpoints)
    }
}
