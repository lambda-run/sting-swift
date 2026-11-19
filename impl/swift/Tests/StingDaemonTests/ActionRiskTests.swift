import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime

private struct RiskFixture: ActionRiskClassifying {
    let decision: ActionRiskDecision
    func classify(_ input: String) async throws -> ActionRiskDecision { decision }
}
private struct RiskToolModel: ModelProvider {
    let call: ActionCall
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { output in
            if messages.last?.role == .tool {
                output.yield(.text("Done"))
            } else {
                output.yield(.toolCall(call))
            }
            output.finish()
        }
    }
}

struct ActionRiskTests {
    @Test func malformedAndUncertainDecisionsNeverAuthorize() throws {
        for confidence in [Double.nan, -.infinity, 0.94, 1.01] {
            #expect(
                !ActionRiskDecision(
                    level: .l2, confidence: confidence, reason: "", classifier: "test"
                ).allowsAutomaticApproval)
        }
        #expect(
            !ActionRiskDecision(level: .l3, confidence: 1, reason: "", classifier: "test")
                .allowsAutomaticApproval)
        let valid = Data(
            #"{"answers":[{"type":"choice","name":"risk","choice":"L2","confidence":0.99}]}"#.utf8)
        #expect(try OpenAIActionRiskClassifier.decode(valid).allowsAutomaticApproval)
        for invalid in [
            #"{"answers":[]}"#, #"{"answers":[{"type":"refusal","name":"risk"}]}"#,
            #"{"answers":[{"type":"choice","name":"risk","choice":"L0","confidence":1}]}"#,
        ] {
            #expect(throws: (any Error).self) {
                try OpenAIActionRiskClassifier.decode(Data(invalid.utf8))
            }
        }
    }

    @Test(arguments: [ActionRiskLevel.l2, .l3])
    func automaticModeUsesClassifierAndRecordsItsDecision(level: ActionRiskLevel) async throws {
        let engine = try WorkspaceEngine()
        let initial = await engine.snapshot()
        let root = try #require(initial.primaryWorkspace?.id)
        let folder = try #require(
            await engine.send(.create(parentID: root, title: "Before", content: .folder)))
        await engine.configureModel(
            id: "fixture",
            provider: RiskToolModel(
                call: ActionCall(
                    id: "rename", name: "resource_rename",
                    arguments: ["resourceID": .string(folder), "title": .string("After")])))
        await engine.configureRiskClassifier(
            id: "fixture",
            classifier: RiskFixture(
                decision: .init(
                    level: level, confidence: 1, reason: "Fixture decision", classifier: "fixture"))
        )
        let reply = try #require(
            await engine.send(
                .send(
                    parentID: root, text: "Rename folder", providerID: "fixture",
                    approvalMode: .automatic)))
        for _ in 0..<200 {
            let state = await engine.snapshot()
            if state.node(reply)?.status != .running || state.hostRequests?.isEmpty == false {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let state = await engine.snapshot()
        #expect(
            state.nodes.first(where: { $0.actionCall?.id == "rename" })?.actionRisk?.level == level)
        #expect(state.node(folder)?.title == (level == .l2 ? "After" : "Before"))
        #expect((state.hostRequests?.isEmpty == false) == (level == .l3))
        await engine.shutdown()
    }
}

private final class RiskDecisionTransport: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard request.url?.path == "/v1/decisions", request.httpMethod == "POST" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(
            self,
            didLoad: Data(
                #"{"answers":[{"type":"choice","name":"risk","choice":"L2","confidence":0.99}]}"#
                    .utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension ActionRiskTests {
    @Test func decisionsAdapterUsesDedicatedEndpoint() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RiskDecisionTransport.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let classifier = OpenAIActionRiskClassifier(apiKey: "fixture", session: session)
        let decision = try await classifier.classify("Rename a local workspace folder")
        #expect(decision.level == .l2)
        #expect(decision.allowsAutomaticApproval)
    }

    @Test func classifierFailureStopsAutomaticExecution() async throws {
        let engine = try WorkspaceEngine()
        let root = try #require(await engine.snapshot().primaryWorkspace?.id)
        let folder = try #require(
            await engine.send(.create(parentID: root, title: "Before", content: .folder)))
        // This provider emits a tool call even when asked to classify. It must
        // be rejected, never interpreted as an approval or executed recursively.
        await engine.configureModel(
            id: "bad-classifier",
            provider: RiskToolModel(
                call: ActionCall(
                    id: "rename", name: "resource_rename",
                    arguments: ["resourceID": .string(folder), "title": .string("After")])))
        _ = try await engine.send(
            .send(
                parentID: root, text: "Rename", providerID: "bad-classifier",
                approvalMode: .automatic))
        for _ in 0..<200 {
            if await engine.snapshot().hostRequests?.isEmpty == false { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let state = await engine.snapshot()
        #expect(state.hostRequests?.isEmpty == false)
        #expect(state.node(folder)?.title == "Before")
        #expect(state.nodes.first { $0.actionCall?.id == "rename" }?.actionRisk?.level == .l3)
        await engine.shutdown()
    }
}
