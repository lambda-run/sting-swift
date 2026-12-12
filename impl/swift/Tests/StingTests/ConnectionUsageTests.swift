import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRender
import StingRuntime

private struct UsageAccountFixture: ModelProvider {
    var modelID: String? { "fixture-model" }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream {
            $0.yield(.usage(input: 100, output: 20))
            $0.yield(.usage(input: 100, output: 25))
            $0.yield(.decodeRate(17_000))
            $0.yield(.text("OK"))
            $0.finish()
        }
    }
}
struct ConnectionUsageTests {
    @Test func runtimePersistsAccountUsageAcrossToolRunnerAndReload() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        await engine.configureModel(
            id: "Claude",
            provider: RoundRobinModelProvider([UsageAccountFixture()], accountIDs: ["api:work"]))
        let chat = try #require(
            await engine.send(.create(parentID: nil, title: "Usage", content: .conversation)))
        let responseID = try #require(
            await engine.send(.send(parentID: chat, text: "Hello", providerID: "Claude")))
        var response: ResourceNode?
        for _ in 0..<100 {
            response = await engine.snapshot().nodes.first { $0.id == responseID }
            if response?.status == .complete { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(response?.status == .complete)
        #expect(response?.connectionUsage?.count == 1)
        #expect(response?.connectionUsage?.first?.accountID == "api:work")
        #expect(response?.connectionUsage?.first?.modelID == "fixture-model")
        #expect((response?.modelReplySeconds ?? 0) > 0)
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: file)
        #expect(await restored.snapshot().node(responseID)?.connectionUsage?.first?.modelID == "fixture-model")
        #expect(await restored.snapshot().node(responseID)?.connectionUsage?.first?.decodeRate == 17_000)
        let usage = ConnectionUsageOverview(snapshot: await restored.snapshot())
        #expect(usage.accounts["api:work"]?.tokens == 125)
        await restored.shutdown()
    }

    @Test func rotatingRequestsCarryStableAccountAttributionWithoutDoubleCounting() async throws {
        let pool = RoundRobinModelProvider(
            [UsageAccountFixture(), UsageAccountFixture()], accountIDs: ["api:a", "api:b"])
        var records: [String: ConnectionUsage] = [:]
        for _ in 0..<2 {
            for try await event in pool.stream([]) {
                if case .connectionUsage(let usage) = event { records[usage.requestID] = usage }
            }
        }
        #expect(records.count == 2)
        #expect(Set(records.values.map(\.accountID)) == ["api:a", "api:b"])
        #expect(
            records.values.allSatisfy {
                $0.inputTokens == 100 && $0.outputTokens == 25 && !$0.failed
            })
        var node = ResourceNode(title: "Claude", content: .message(role: .assistant, body: "OK"))
        node.connectionUsage = Array(records.values)
        let restored = try WireCodec.decoder().decode(
            ResourceNode.self, from: WireCodec.encoder().encode(node))
        let overview = ConnectionUsageOverview(snapshot: .init(nodes: [restored]))
        #expect(overview.total.tokens == 250 && overview.total.requests == 2)
        #expect(overview.accounts["api:a"]?.tokens == 125)
        #expect(overview.accounts["api:b"]?.tokens == 125)
    }
    @Test func ratesUseMeasuredRequestTimeAndLegacyTokensStayUnattributed() {
        var current = ResourceNode(title: "Claude", content: .message(role: .assistant, body: "OK"))
        current.connectionUsage = [
            .init(
                requestID: "r", accountID: "api:work", inputTokens: 80, outputTokens: 20, seconds: 2
            )
        ]
        var old = ResourceNode(title: "ChatGPT", content: .message(role: .assistant, body: "old"))
        old.metrics.tokens = 900
        var missing = ResourceNode(
            title: "Claude", content: .message(role: .assistant, body: "unknown"))
        missing.connectionUsage = [
            .init(requestID: "missing", accountID: "api:other", seconds: 4, failed: true)
        ]
        let overview = ConnectionUsageOverview(snapshot: .init(nodes: [current, old, missing]))
        #expect(overview.total.tokens == 1000)
        #expect(overview.total.burnRate == 50)
        #expect(overview.accounts["api:work"]?.burnRate == 50)
        #expect(overview.accounts["api:work"]?.outputRate == 10)
        #expect(overview.accounts["api:other"]?.tokens == nil)
        #expect(overview.accounts["api:other"]?.burnRate == nil)
        #expect(overview.total.requests == 2 && overview.total.failures == 1)
        #expect(overview.maximumAccountTokens == 100)
    }
}
