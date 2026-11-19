import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime

struct CredentialBoundaryTests {
    @Test func legacyVaultEntriesRemainAPIKeysAndBearerEntriesRoundTrip() throws {
        let old = Data(
            #"{"name":"Claude","baseURL":"https://api.anthropic.com/v1","model":"fixture","style":"anthropic","key":"fixture-key"}"#
                .utf8)
        let legacy = try JSONDecoder().decode(ConnectionVault.Entry.self, from: old)
        #expect(legacy.endpoint.authentication == .apiKey)
        #expect(
            try legacy.endpoint.request("messages").value(forHTTPHeaderField: "x-api-key")
                == "fixture-key")
        let entry = ConnectionVault.Entry(
            name: "Claude",
            endpoint: .init(
                baseURL: "https://api.anthropic.com/v1", model: "fixture", style: .anthropic,
                apiKey: "fixture-access-token", authentication: .bearerToken))
        let restored = try JSONDecoder().decode(
            ConnectionVault.Entry.self, from: JSONEncoder().encode(entry))
        #expect(restored == entry)
        #expect(restored.endpoint.authentication == .bearerToken)
        #expect(
            try restored.endpoint.request("messages").value(forHTTPHeaderField: "x-api-key") == nil)
    }

    @Test func daemonAcceptsOnlyEphemeralSessionAndDoesNotPersistIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        let session = ChatGPTSession(
            accessToken: "fixture-disposable-access-token", model: "fixture-model",
            expiresAt: Date().addingTimeInterval(600))
        let reply = await DaemonSession(engine: engine).handle(
            WireRequest(id: "connect", operation: .connectChatGPT(session: session)))
        #expect(reply.error == nil)
        let response = String(decoding: try WireCodec.encoder().encode(reply), as: UTF8.self)
        let persisted = try String(contentsOf: file, encoding: .utf8)
        #expect(!response.contains(session.accessToken) && !persisted.contains(session.accessToken))
        #expect(!response.contains("refreshToken") && !persisted.contains("refreshToken"))
        let request = WireRequest(id: "private-pipe", operation: .connectChatGPT(session: session))
        let decoded = try WireCodec.decoder().decode(
            WireRequest.self, from: WireCodec.encoder().encode(request))
        guard case .connectChatGPT(let grant) = decoded.operation else {
            Issue.record("Session was lost")
            return
        }
        #expect(grant.model == session.model && grant.accessToken == session.accessToken)
    }

    @Test func expiredSessionFailsWithoutReadingKeychainOrUsingNetwork() async throws {
        let engine = try WorkspaceEngine()
        let session = ChatGPTSession(
            accessToken: "fixture-expired-token", model: "fixture-model",
            expiresAt: Date().addingTimeInterval(-1))
        let reply = await DaemonSession(engine: engine).handle(
            WireRequest(id: "expired", operation: .connectChatGPT(session: session)))
        #expect(reply.error != nil)
        #expect(reply.error?.contains(session.accessToken) == false)
    }
}
