import Foundation
import Testing
import StingProtocol
import StingProviders
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class GeminiDecisionFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/decisions",
            request.httpMethod == "POST", request.value(forHTTPHeaderField: "Authorization") == nil
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let key = request.value(forHTTPHeaderField: "x-goog-api-key")
        let code = key == "bad-key" ? 403 : 200
        let body: String
        switch key {
        case "risk-key":
            body = #"{"answers":{"choice":{"type":"choice","choice":"L2","confidence":0.99,"probabilities":{"L1":0.01,"L2":0.98,"L3":0.01}}},"usage":{"total_input_tokens":80,"total_output_tokens":0}}"#
        case "progress-key":
            // The adapter validates the returned keys against the exact question it sent.
            body = #"{"answers":{"choice":{"type":"choice","choice":"extend","confidence":0.90,"probabilities":{"extend":0.90,"cycle":0.02,"runaway":0.02,"stop":0.06}}}}"#
        default:
            body = #"{"answers":{"choice":{"type":"choice","choice":"interrupt","confidence":0.91,"probabilities":{"update":0.03,"wait":0.02,"interrupt":0.94,"subtask":0.01}}},"usage":{"total_input_tokens":120,"total_output_tokens":0}}"#
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct GeminiDecisionTests {
    private func endpoint(key: String = "test-key") -> ProxyEndpoint {
        .init(baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            model: GeminiDecisionClient.modelID, style: .openAI, apiKey: key)
    }
    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GeminiDecisionFixture.self]
        return URLSession(configuration: configuration)
    }

    @Test func requestUsesTypedGoogleEndpointAndFourChoices() throws {
        let client = try GeminiDecisionClient(endpoint: endpoint())
        let request = try client.request(input: "Conversation context", instructions: "Choose based on intent",
            criteria: Dictionary(uniqueKeysWithValues: MessageQueueAction.allCases.map { ($0.rawValue, $0.detail) }))
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/decisions")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let bodyData = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        #expect(body["model"] as? String == "gemini-decision-1")
        #expect(body["input"] as? String == "Conversation context")
        #expect(body["messages"] == nil && body["stream"] == nil)
        let questions = try #require(body["questions"] as? [String: [String: Any]])
        #expect(questions.count == 1 && questions["choice"]?["type"] as? String == "choice")
        let criteria = try #require(questions["choice"]?["criteria"] as? [String: String])
        #expect(Set(criteria.keys) == Set(["update", "wait", "interrupt", "subtask"]))
    }

    @Test func thirdPartyAndOAuthCredentialsCannotBeForwardedToGoogle() {
        for url in ["https://example.com/v1beta/openai", "http://generativelanguage.googleapis.com/v1beta",
            "https://generativelanguage.googleapis.com.evil.test/v1beta", "https://generativelanguage.googleapis.com:444/v1beta"] {
            var value = endpoint(); value.baseURL = url
            #expect(throws: (any Error).self) { try GeminiDecisionClient(endpoint: value) }
        }
        var value = endpoint(); value.authentication = .bearerToken
        #expect(throws: (any Error).self) { try GeminiDecisionClient(endpoint: value) }
    }

    @Test func queueAdapterUsesTypedResultAndReportsZeroGeneratedTokens() async throws {
        let model = try GeminiQueueDecisionModel(endpoint: endpoint(), session: session())
        var output = "", generated: Int?
        for try await event in model.stream([.init(role: .user, content: "Synthetic conversation")]) {
            if case .text(let text) = event { output += text }
            if case .usage(let input, let tokens) = event { #expect(input == 120); generated = tokens }
        }
        let decision = MessageQueueClassifier.parseDecision(output)
        #expect(decision.action == .interrupt && decision.source == .model)
        #expect(decision.confidence == 0.91)
        #expect(decision.probabilities?["interrupt"] == 0.94)
        #expect(generated == 0 && model.modelID == "gemini-decision-1")
    }

    @Test func dedicatedBackendAlsoSupportsActionRiskChecks() async throws {
        let classifier = try GeminiActionRiskClassifier(endpoint: endpoint(key: "risk-key"), session: session())
        let decision = try await classifier.classify("Synthetic local edit")
        #expect(decision.level == .l2 && decision.allowsAutomaticApproval)
    }

    @Test func progressReviewUsesItsOwnChoicesThroughTheConnectionPool() async throws {
        let model = try GeminiQueueDecisionModel(endpoint: endpoint(key: "progress-key"), session: session())
        let pool = RoundRobinModelProvider([model])
        let review = try await AgentProgressReview.evaluate("Synthetic progress evidence", model: pool)
        #expect(review == .extend)
    }

    @Test func authenticationFailureIsNotAValidModelChoice() async throws {
        let model = try GeminiQueueDecisionModel(endpoint: endpoint(key: "bad-key"), session: session())
        let decision = await MessageQueueClassifier.evaluate(context: "Synthetic", model: model)
        #expect(decision.source == .failed && decision.isFallback)
    }

    @Test func malformedOrUnknownChoicesAreRejected() {
        let allowed = Set(MessageQueueAction.allCases.map(\.rawValue))
        for payload in [#"{"answers":{}}"#,
            #"{"answers":{"choice":{"type":"choice","choice":"delete","confidence":1,"probabilities":{"delete":1}}}}"#,
            #"{"answers":{"choice":{"type":"choice","choice":"wait","confidence":2,"probabilities":{"update":0,"wait":1,"interrupt":0,"subtask":0}}}}"#,
            #"{"answers":{"choice":{"type":"choice","choice":"wait","confidence":0.8,"probabilities":{"update":0.5,"wait":0.5,"interrupt":0.5,"subtask":0.5}}}}"#] {
            #expect(throws: (any Error).self) { try GeminiDecisionClient.decode(Data(payload.utf8), allowed: allowed) }
        }
    }
}
