import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime

struct HeadlessConnectionTests {
    @Test func ambientCredentialsDoNotImplicitlyConnect() throws {
        #expect(
            try HeadlessModelConnection.load(
                arguments: [], environment: ["OPENAI_API_KEY": "fixture-owner-key"]) == nil)
        #expect(throws: WorkspaceError.self) {
            try HeadlessModelConnection.load(arguments: ["--model", "fixture"], environment: [:])
        }
    }

    @Test(arguments: ["openai", "claude"])
    func eachInstallationUsesOnlyItsSuppliedCredential(provider: String) throws {
        let prefix = provider == "openai" ? "OPENAI" : "ANTHROPIC"
        let arguments = ["--model-provider", provider, "--model", "fixture-model"]
        let alice = try #require(
            try HeadlessModelConnection.load(
                arguments: arguments, environment: [prefix + "_API_KEY": "fixture-alice"]))
        let bob = try #require(
            try HeadlessModelConnection.load(
                arguments: arguments, environment: [prefix + "_API_KEY": "fixture-bob"]))
        let first = try alice.endpoint().request("models"),
            second = try bob.endpoint().request("models")
        #expect(first.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-alice")
        #expect(second.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-bob")
        #expect(alice.model == "fixture-model" && bob.model == "fixture-model")
        #expect(alice.id == (provider == "openai" ? "OpenAI" : "Claude"))
    }

    @Test func ambiguousMissingAndMalformedCredentialsFailWithoutLeakingValues() throws {
        let arguments = ["--model-provider", "claude", "--model", "fixture"]
        for env in [
            [:], ["ANTHROPIC_API_KEY": "fixture-key", "ANTHROPIC_ACCESS_TOKEN": "fixture-token"],
            ["ANTHROPIC_API_KEY": "fixture\nsecret"],
        ] {
            do {
                _ = try HeadlessModelConnection.load(arguments: arguments, environment: env)
                Issue.record("Invalid credentials were accepted")
            } catch {
                for value in env.values { #expect(!error.localizedDescription.contains(value)) }
            }
        }
        #expect(throws: WorkspaceError.self) {
            try HeadlessModelConnection.load(arguments: ["--model-provider"], environment: [:])
        }
        #expect(throws: WorkspaceError.self) {
            try HeadlessModelConnection.load(
                arguments: ["--model-provider", "unknown"], environment: [:])
        }
        #expect(throws: WorkspaceError.self) {
            try HeadlessModelConnection.load(
                arguments: arguments + ["--model", "again"], environment: [:])
        }
    }

    @Test func tokenFilesRotateAndSendBearerWithoutAPIKeyHeader() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("fixture-first\n".utf8).write(to: file)
        let connection = try #require(
            try HeadlessModelConnection.load(
                arguments: ["--model-provider", "claude"],
                environment: [
                    "ANTHROPIC_ACCESS_TOKEN_FILE": file.path, "ANTHROPIC_MODEL": "fixture",
                ]))
        let first = try connection.endpoint().request("messages")
        #expect(first.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-first")
        #expect(first.value(forHTTPHeaderField: "x-api-key") == nil)
        #expect(first.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        try Data("fixture-rotated".utf8).write(to: file, options: .atomic)
        #expect(
            try connection.endpoint().request("messages").value(forHTTPHeaderField: "Authorization")
                == "Bearer fixture-rotated")
        try Data().write(to: file)
        #expect(throws: WorkspaceError.self) { try connection.endpoint() }
    }

    @Test func oldWireClientsDefaultToAPIKeysAndNewClientsPreserveTokenMode() async throws {
        let legacy = Data(
            #"{"configureProxy":{"id":"Claude","baseURL":"https://api.anthropic.com/v1","model":"fixture","style":"anthropic","key":"fixture-key"}}"#
                .utf8)
        guard
            case .configureProxy(_, _, _, _, _, let authentication) = try WireCodec.decoder()
                .decode(RuntimeOperation.self, from: legacy)
        else {
            Issue.record("Lost legacy operation")
            return
        }
        #expect(authentication == nil)
        let operation = RuntimeOperation.configureProxy(
            id: "Claude", baseURL: "https://api.anthropic.com/v1", model: "fixture",
            style: .anthropic, key: "fixture-token", authentication: .bearerToken)
        let decoded = try WireCodec.decoder().decode(
            RuntimeOperation.self, from: WireCodec.encoder().encode(operation))
        guard case .configureProxy(_, _, _, _, _, let mode) = decoded else {
            Issue.record("Lost token mode")
            return
        }
        #expect(mode == .bearerToken)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json"),
            engine = try WorkspaceEngine(file: file)
        let reply = await DaemonSession(engine: engine).handle(
            .init(id: "connect", operation: decoded))
        #expect(reply.error == nil)
        #expect(
            !String(decoding: try WireCodec.encoder().encode(reply), as: UTF8.self).contains(
                "fixture-token"))
        await engine.shutdown()
        #expect(
            !String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("fixture-token"))
    }
}
