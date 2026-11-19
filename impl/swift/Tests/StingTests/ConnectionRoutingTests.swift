import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRender
import StingRuntime

private struct RoutingFixture: ModelProvider {
    let text: String
    var fails = false
    func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            if !text.isEmpty { continuation.yield(.text(text)) }
            if fails {
                continuation.finish(throwing: WorkspaceError.invalid("offline"))
            } else {
                continuation.finish()
            }
        }
    }
}
private func routingReply(_ pool: RoundRobinModelProvider) async throws -> String {
    var value = ""
    for try await event in pool.stream([]) { if case .text(let text) = event { value += text } }
    return value
}
struct ConnectionRoutingTests {
    @Test func tableFooterFollowsAccountsAndKeepsStorageLabelsReadable() throws {
        for height in [700.0, 1100.0] {
            var list = DisplayList(width: 740, height: height)
            ConnectionTableLayout.draw(rows: [.init(id: "api:a", provider: "Claude",
                account: "Work", model: "Sonnet", enabled: true,
                allowance: .init(remaining: 25, limit: 100, label: "25% left", detail: "Monthly budget"))],
                roundRobin: true, page: 0, width: 740, height: height,
                credentialStorage: "Local JSON", into: &list)
            let storage = try #require(list.hits.first { $0.value == "credentials.localJSON" })
            let row = ConnectionTableGeometry(width: 740, height: height).row(0)
            #expect(storage.rect.y > row.y + row.height)
            #expect(storage.rect.y < row.y + row.height + 100)
            #expect(storage.rect.width >= 80)
            #expect(list.hits.contains { $0.value == "filter:attention" })
            #expect(list.commands.contains {
                if case .rounded(_, 2, let ink) = $0 { return ink == .success }
                return false
            })
        }
    }

    @Test func priorityFallsBackBeforeOutputAndStartsAtFirstAccountAgain() async throws {
        let pool = RoundRobinModelProvider(
            [
                RoutingFixture(text: "", fails: true), RoutingFixture(text: "second"),
            ], accountIDs: ["first", "second"], routing: .priority)
        #expect(try await routingReply(pool) == "second")
        #expect(try await routingReply(pool) == "second")
    }
    @Test func priorityNeverReplaysPartialOutput() async throws {
        let pool = RoundRobinModelProvider(
            [
                RoutingFixture(text: "partial", fails: true), RoutingFixture(text: "wrong"),
            ], routing: .priority)
        var output = ""
        do {
            for try await event in pool.stream([]) {
                if case .text(let value) = event { output += value }
            }
            Issue.record("Expected stream failure")
        } catch { #expect(output == "partial") }
    }
    @Test func autoAvoidsAnAccountAfterFailure() async throws {
        let pool = RoundRobinModelProvider(
            [
                RoutingFixture(text: "", fails: true), RoutingFixture(text: "healthy"),
            ], accountIDs: ["broken", "healthy"], routing: .auto)
        #expect(try await routingReply(pool) == "healthy")
        var firstAccount: String?
        for try await event in pool.stream([]) {
            if case .connectionUsage(let value) = event, firstAccount == nil {
                firstAccount = value.accountID
            }
        }
        #expect(firstAccount == "healthy")
    }
    @Test func preferencesRoundTripAndLegacyStateStillDecodes() throws {
        var state = ConnectionVault.State()
        state.routing = .auto
        state.accountOrder = ["chat:a", "api:b"]
        state.defaults = ["general": .init(accountID: "api:b", model: "model")]
        #expect(
            try JSONDecoder().decode(ConnectionVault.State.self, from: JSONEncoder().encode(state))
                == state)
        let legacy = Data(#"{"entries":[],"selected":"none","roundRobin":true}"#.utf8)
        let decoded = try JSONDecoder().decode(ConnectionVault.State.self, from: legacy)
        #expect(decoded.roundRobin == true && decoded.routing == nil && decoded.defaults == nil)
    }
    @Test func screenHasRealControlsAndDoesNotInventQuota() {
        for width in [600.0, 740.0, 1024.0] {
            var list = DisplayList(width: width, height: 780)
            ConnectionTableLayout.draw(
                rows: [
                    .init(
                        id: "api:1", provider: "Claude", account: "Work", model: "Sonnet",
                        enabled: true)
                ],
                roundRobin: false, page: 0, width: width, height: 780, routing: .priority,
                into: &list)
            #expect(list.hits.contains { $0.value == "add:openRouter" })
            #expect(list.hits.contains { $0.value == "drag:api:1" })
            #expect(list.hits.contains { $0.value == "default:vision" })
            #expect(
                !list.hits.contains { $0.value == "credentials.storage" || $0.value == "morph" })
            #expect(list.hits.allSatisfy { $0.rect.x >= 0 && $0.rect.x + $0.rect.width <= width })
            #expect(
                list.commands.contains {
                    if case .text(_, let text, _, _, _) = $0 { return text == "Not reported" }
                    return false
                })
        }
    }
    @Test func brandsUseThePreparedImagePipeline() {
        for brand in ConnectionBrand.allCases {
            var list = DisplayList(width: 40, height: 40)
            brand.draw(in: Rect(0, 0, 24, 24), into: &list)
            #expect(
                list.commands.contains {
                    if case .imagePreview(_, let source, false) = $0 {
                        return SVGPreviewSource.decode(source) != nil
                    }
                    return false
                })
        }
    }
}

private actor VisionRequests {
    var ordinary = 0
    var vision = 0
    func record(_ isVision: Bool) { if isVision { vision += 1 } else { ordinary += 1 } }
}
private struct VisionFixture: ModelProvider {
    let recorder: VisionRequests
    let isVision: Bool
    func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await recorder.record(isVision)
                continuation.yield(.text("done"))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
extension ConnectionRoutingTests {
    @Test func imageHistoryUsesVisionOverrideWhileTextUsesGeneralModel() async throws {
        let recorder = VisionRequests()
        let general = VisionFixture(recorder: recorder, isVision: false)
        let vision = VisionFixture(recorder: recorder, isVision: true)
        let image = ModelImage(mediaType: "image/png", data: Data([1, 2, 3]), path: "image.png")
        let registry = ActionRegistry()
        let context = ActionContext(workspaceID: "fixture", origin: .model)
        try await AgentRunner.run(
            messages: [.init(role: .user, content: "hello")], model: general,
            visionModel: vision, registry: registry, context: context, emit: { _ in })
        let result = ActionResult(callID: "image", content: .object(["image": image.value]))
        try await AgentRunner.run(
            messages: [.init(role: .tool, toolResults: [result])], model: general,
            visionModel: vision, registry: registry, context: context, emit: { _ in })
        #expect(await recorder.ordinary == 1)
        #expect(await recorder.vision == 1)
    }
}
