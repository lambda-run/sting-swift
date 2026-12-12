import Foundation
import Network
import Testing
import StingProtocol
@testable import StingLink

private final class MemoryPairingStore: HostPairingStateStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: Data?
    func load() throws -> HostPairingState? {
        try lock.withLock {
            try bytes.map { try JSONDecoder().decode(HostPairingState.self, from: $0) }
        }
    }
    func save(_ state: HostPairingState) throws {
        try lock.withLock { bytes = try JSONEncoder().encode(state) }
    }
    func remove() { lock.withLock { bytes = nil } }
}

@Suite struct PersistentPairingTests {
    @Test func pairingSurvivesNewStoreAndPauseDoesNotForget() async throws {
        let storage = MemoryPairingStore()
        let first = HostPairingStore(storage: storage)
        let pairing = try await first.enable()
        let restarted = HostPairingStore(storage: storage)
        #expect(try await restarted.enabledPairing() == pairing)
        try await restarted.pause()
        #expect(try await restarted.savedState()?.pairing == pairing)
        #expect(try await HostPairingStore(storage: storage).enabledPairing() == nil)
        #expect(try await restarted.enable() == pairing)
        try await restarted.forget()
        #expect(try await first.enabledPairing() == nil)
        let fresh = try await first.enable()
        #expect(fresh.key != pairing.key)
        #expect(fresh.name != pairing.name)
    }
    @Test func codeFormattingExpirationAndAttemptLimit() throws {
        #expect(try ShortPairingCode("0123-4567").formatted == "0123 4567")
        #expect(throws: (any Error).self) { try ShortPairingCode("123456") }
        #expect(throws: (any Error).self) { try ShortPairingCode("１２３４５６７８") }
        let now = Date()
        var window = PairingCodeWindow(
            code: try ShortPairingCode("12345678"), now: now, lifetime: 300, attempts: 2)
        try window.beginAttempt(now: now)
        try window.beginAttempt(now: now)
        #expect(throws: (any Error).self) { try window.beginAttempt(now: now) }
        var expired = PairingCodeWindow(
            code: try ShortPairingCode("12345678"), now: now, lifetime: 1)
        #expect(throws: (any Error).self) {
            try expired.beginAttempt(now: now.addingTimeInterval(2))
        }
        var consumed = PairingCodeWindow(code: try ShortPairingCode("12345678"), now: now)
        consumed.consume()
        #expect(throws: (any Error).self) { try consumed.beginAttempt(now: now) }
    }
    @Test func passwordExchangeConfirmsOnlyMatchingCodeAndContext() throws {
        let phone = try PairingPasswordExchange(role: .phone, code: "01234567", service: "test")
        let mac = try PairingPasswordExchange(role: .mac, code: "01234567", service: "test")
        let phoneKey = try phone.complete(peerMessage: mac.message),
            macKey = try mac.complete(peerMessage: phone.message)
        #expect(phoneKey == macKey)
        let keys = PairingSessionKeys(shared: phoneKey, phone: phone.message, mac: mac.message)
        #expect(keys.verify(keys.confirmation("mac"), role: "mac"))
        #expect(!keys.verify(keys.confirmation("phone"), role: "mac"))
        let pairing = try LinkPairing.fresh(name: "persistent")
        #expect(try keys.open(keys.seal(pairing)) == pairing)
        var ciphertext = try keys.seal(pairing)
        ciphertext[ciphertext.count - 1] ^= 1
        #expect(throws: (any Error).self) { try keys.open(ciphertext) }
        for wrong in [("87654321", "test"), ("01234567", "other-mac")] {
            let a = try PairingPasswordExchange(role: .phone, code: wrong.0, service: wrong.1)
            let b = try PairingPasswordExchange(role: .mac, code: "01234567", service: "test")
            let ak = try a.complete(peerMessage: b.message),
                bk = try b.complete(peerMessage: a.message)
            #expect(ak != bk)
        }
    }
    @Test @MainActor func shortCodeExchangesRealCredentialOnceAndRejectsWrongCode() async throws {
        let pairing = try LinkPairing.fresh(name: "real-credential")
        let server = ShortCodePairingServer()
        let port = try await server.start(
            pairing: pairing, displayName: "Test Mac", localOnly: true)
        defer { server.stop() }
        let name = try #require(server.serviceName)
        let invitation = try #require(server.invitation)
        let mac = NearbyPairingMac(
            name: name,
            endpoint: .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!))
        let wrong = invitation.code.value == "00000000" ? "11111111" : "00000000"
        do {
            _ = try await ShortCodePairingClient.pair(with: mac, code: wrong)
            Issue.record("Wrong short code returned a permanent credential")
        } catch {}
        #expect(server.invitation?.remainingAttempts == 4)
        let received = try await ShortCodePairingClient.pair(
            with: mac, code: invitation.code.formatted)
        #expect(received == pairing)
        // The invitation is consumed, but the saved workspace credential is unchanged.
        try await Task.sleep(for: .milliseconds(50))
        #expect(server.invitation == nil)
    }
    @Test @MainActor func savedCredentialReconnectsToRestartedWorkspaceServer() async throws {
        let storage = MemoryPairingStore()
        let owner = HostPairingStore(storage: storage)
        let pairing = try await owner.enable()
        let server = WorkspaceLinkServer()
        let handler: WorkspaceLinkServer.Handler = { request in
            LinkReply(
                reply: WireReply(id: request.id, snapshot: WorkspaceSnapshot()),
                host: LinkHostInfo(name: "test", model: "", canSend: false))
        }
        let firstPort = try await server.start(pairing: pairing, localOnly: true, handler: handler)
        let first = try LinkPairing(
            name: pairing.name, key: pairing.key, host: "127.0.0.1", port: firstPort)
        _ = try await LinkExchange(pairing: first).request(
            WireCodec.encoder().encode(WireRequest(id: "before")), timeout: 3)
        server.stop()
        let restored = try #require(await HostPairingStore(storage: storage).enabledPairing())
        let secondPort = try await server.start(
            pairing: restored, localOnly: true, handler: handler)
        defer { server.stop() }
        let second = try LinkPairing(
            name: pairing.name, key: pairing.key, host: "127.0.0.1", port: secondPort)
        let data = try await LinkExchange(pairing: second).request(
            WireCodec.encoder().encode(WireRequest(id: "after")), timeout: 3)
        #expect(try WireCodec.decoder().decode(LinkReply.self, from: data).reply.id == "after")
        try await owner.forget()
        let replacement = try await owner.enable()
        server.stop()
        let replacedPort = try await server.start(
            pairing: replacement, localOnly: true, handler: handler)
        let revoked = try LinkPairing(
            name: pairing.name, key: pairing.key, host: "127.0.0.1", port: replacedPort)
        do {
            _ = try await LinkExchange(pairing: revoked).request(
                WireCodec.encoder().encode(WireRequest(id: "revoked")), timeout: 1)
            Issue.record("A forgotten phone was still authorized")
        } catch {}
    }
}
