import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

private struct AccountFixture: ModelProvider {
    let name: String
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream {
            $0.yield(.text(name))
            $0.finish()
        }
    }
}
private func reply(_ pool: RoundRobinModelProvider) async throws -> String {
    var text = ""
    for try await event in pool.stream([]) { if case .text(let value) = event { text += value } }
    return text
}
private struct FailedAccountFixture: ModelProvider {
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream {
            $0.yield(.text("partial"))
            $0.finish(throwing: WorkspaceError.invalid("fixture failure"))
        }
    }
}
struct ConnectionPoolTests {
    @Test func failedStreamIsNotReplayedOnAnotherAccount() async throws {
        let pool = RoundRobinModelProvider([FailedAccountFixture(), AccountFixture(name: "second")])
        var partial = ""
        do {
            for try await event in pool.stream([]) {
                if case .text(let value) = event { partial += value }
            }
            Issue.record("Expected failure")
        } catch { #expect(partial == "partial") }
        #expect(try await reply(pool) == "second")
    }
    @Test func rotatesAndPreservesCursorWhenCredentialsRefresh() async throws {
        let pool = RoundRobinModelProvider([AccountFixture(name: "a"), AccountFixture(name: "b")])
        #expect(try await reply(pool) == "a")
        await pool.update([
            AccountFixture(name: "a-refreshed"), AccountFixture(name: "b-refreshed"),
        ])
        #expect(try await reply(pool) == "b-refreshed")
        #expect(try await reply(pool) == "a-refreshed")
        await pool.update([AccountFixture(name: "b")])
        #expect(try await reply(pool) == "b")
        await pool.update([])
        await #expect(throws: WorkspaceError.self) { try await reply(pool) }
    }
    @Test func concurrentRequestsClaimAccountsEvenly() async throws {
        let pool = RoundRobinModelProvider([
            AccountFixture(name: "a"), AccountFixture(name: "b"), AccountFixture(name: "c"),
        ])
        let results = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<30 { group.addTask { try await reply(pool) } }
            var values: [String] = []
            for try await value in group { values.append(value) }
            return values
        }
        for name in ["a", "b", "c"] { #expect(results.filter { $0 == name }.count == 10) }
    }
    @Test func legacyVaultAndIndependentAccounts() throws {
        let legacy = Data(
            #"{"entries":[{"name":"Claude","baseURL":"https://api.anthropic.com/v1","model":"fixture","style":"anthropic","key":"one"}],"selected":"Claude"}"#
                .utf8)
        var state = try JSONDecoder().decode(ConnectionVault.State.self, from: legacy)
        #expect(state.roundRobin == nil && state.entries[0].id == "Claude")
        var second = ConnectionVault.Entry(
            name: "Claude",
            endpoint: .init(
                baseURL: "https://api.anthropic.com/v1", model: "fixture", style: .anthropic,
                apiKey: "two"))
        second.accountID = "second"
        state.upsert(second)
        #expect(state.entries.count == 2)
        second.key = "updated"
        state.upsert(second)
        #expect(state.entries.count == 2 && state.entries.last?.key == "updated")
        state.entries[0].enabled = false
        state.roundRobin = true
        #expect(
            try JSONDecoder().decode(ConnectionVault.State.self, from: JSONEncoder().encode(state))
                == state)
    }
    @Test func poolSecretsNeverEnterSnapshotsOrSavedWorkspace() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        let credentials = [
            ModelConnectionCredential(
                baseURL: "https://api.anthropic.com/v1", model: "fixture", style: .anthropic,
                key: "fixture-pool-secret")
        ]
        let request = WireRequest(
            id: "pool", operation: .configureConnectionPool(id: "Claude", credentials: credentials))
        let decoded = try WireCodec.decoder().decode(
            WireRequest.self, from: WireCodec.encoder().encode(request))
        let response = await DaemonSession(engine: engine).handle(decoded)
        #expect(response.error == nil)
        #expect(
            !String(decoding: try WireCodec.encoder().encode(response), as: UTF8.self).contains(
                "fixture-pool-secret"))
        #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("fixture-pool-secret"))
    }
    @Test func accountTableExposesRowsAndControls() {
        var list = DisplayList(width: 715, height: 780)
        ConnectionTableLayout.draw(
            rows: [
                .init(
                    id: "chat:1", provider: "ChatGPT", account: "first@example.invalid",
                    model: "model", enabled: true),
                .init(
                    id: "api:2", provider: "Claude", account: "api.anthropic.com", model: "claude",
                    enabled: false),
            ], roundRobin: true, page: 0, width: 715, height: 780, into: &list)
        #expect(list.hits.contains { $0.action == .select && $0.value == "credentials.localJSON" })
        #expect(list.hits.contains { $0.action == .select && $0.value == "credentials.import" })
        #expect(list.hits.contains { $0.action == .select && $0.value == "routing:roundRobin" })
        #expect(list.hits.contains { $0.action == .connection && $0.value == "add:openRouter" })
        for id in ["chat:1", "api:2"] {
            #expect(list.hits.contains { $0.action == .select && $0.value == id })
            #expect(list.hits.contains { $0.action == .toggle && $0.value == id })
        }
        #expect(list.hits.allSatisfy { $0.rect.x >= 0 && $0.rect.x + $0.rect.width <= 715 })
    }
}
