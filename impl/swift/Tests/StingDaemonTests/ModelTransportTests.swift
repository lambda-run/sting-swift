import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
import Testing
import StingProtocol
@testable import StingProviders

private final class ModelFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "sting.invalid"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.path.contains("oversized") == true {
            client?.urlProtocol(
                self,
                didReceive: HTTPURLResponse(
                    url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"])!,
                cacheStoragePolicy: .notAllowed)
            // No newline or EOF: the transport must reject before either arrives.
            client?.urlProtocol(self, didLoad: Data(repeating: 58, count: 1_048_577))
            return
        }
        let failed = request.url?.path.contains("failure") == true
        let truncated = request.url?.path.contains("truncated") == true
        let response = HTTPURLResponse(
            url: request.url!, statusCode: failed ? 401 : 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": failed ? "application/json" : "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let body =
            failed
            ? "{\"error\":{\"message\":\"fixture-secret denied\"}}"
            : "data: {\"choices\":[{\"delta\":{\"content\":\"Hello 🗡️\"}}]}\r\n\r\n"
                + (truncated
                    ? ""
                    : "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
        let bytes = Data(body.utf8)
        // Split JSON and multi-byte UTF-8 across actual transport callbacks.
        for offset in stride(from: 0, to: bytes.count, by: 5) {
            client?.urlProtocol(self, didLoad: Data(bytes[offset..<min(offset + 5, bytes.count)]))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct ModelTransportTests {
    @Test func geminiAcceptsCompleteIndexlessCallsAndReplaysTheirSignatures() throws {
        let endpoint = ProxyEndpoint(
            baseURL: OfficialModelEndpoint.gemini, model: "models/gemma-4-26b-a4b-it",
            style: .openAI)
        var decoder = ToolStreamDecoder(endpoint: endpoint)
        let first = #"{"choices":[{"delta":{"tool_calls":[{"id":"first","type":"function","function":{"name":"lookup","arguments":"{}"},"extra_content":{"google":{"thought_signature":"fixture-signature"}}}]}}]}"#
        let second = #"{"choices":[{"delta":{"tool_calls":[{"id":"second","type":"function","function":{"name":"lookup","arguments":"{\"key\":\"value\"}"}}]}}]}"#
        let stop = #"{"choices":[{"delta":{},"finish_reason":"stop"}]}"#
        for event in [first, second, stop] {
            let events = try decoder.consume(Data(event.utf8))
            #expect(!events.contains { if case .toolCall = $0 { true } else { false } })
        }
        let turn = try assistantTurn(from: decoder)
        #expect(turn.toolCalls.map(\.id) == ["first", "second"])
        #expect(turn.toolCalls.last?.arguments["key"]?.string == "value")
        let sent = try chatMessages(for: turn, endpoint: endpoint)
        let calls = try #require(sent.first?["tool_calls"] as? [[String: Any]])
        let extra = calls.first?["extra_content"] as? [String: [String: String]]
        #expect(extra?["google"]?["thought_signature"] == "fixture-signature")
        #expect(calls.last?["extra_content"] == nil)
        for target in [
            ProxyEndpoint(baseURL: endpoint.baseURL, model: "different-model", style: .openAI),
            ProxyEndpoint(baseURL: "https://example.invalid/v1", model: endpoint.model, style: .openAI),
        ] {
            let replay = try chatMessages(for: turn, endpoint: target)
            #expect((replay.first?["tool_calls"] as? [[String: Any]])?.first?["extra_content"] == nil)
        }
        var generic = ToolStreamDecoder(style: .openAI)
        #expect(throws: WorkspaceError.self) { try generic.consume(Data(first.utf8)) }
        var partial = ToolStreamDecoder(endpoint: endpoint)
        #expect(throws: WorkspaceError.self) {
            try partial.consume(Data(#"{"choices":[{"delta":{"tool_calls":[{"function":{"arguments":"{}"}}]}}]}"#.utf8))
        }
    }

    @Test func morphRestoresReasoningAlongsideToolResults() throws {
        let endpoint = ProxyEndpoint(
            baseURL: OfficialModelEndpoint.morph, model: "morph-kimik31", style: .openAI)
        var decoder = ToolStreamDecoder(endpoint: endpoint)
        for event in [
            #"{"choices":[{"delta":{"reasoning_content":"Check "}}]}"#,
            #"{"choices":[{"delta":{"reasoning_content":"the result","tool_calls":[{"index":0,"id":"fixture","function":{"name":"lookup","arguments":"{}"}}]},"finish_reason":"tool_calls"}]}"#,
        ] {
            _ = try decoder.consume(Data(event.utf8))
        }
        let turn = try assistantTurn(from: decoder)
        let sent = try chatMessages(for: turn, endpoint: endpoint)
        #expect(sent.first?["reasoning_content"] as? String == "Check the result")
        #expect(sent.last?["tool_call_id"] as? String == "fixture")
        let gemini = ProxyEndpoint(baseURL: OfficialModelEndpoint.gemini, model: endpoint.model, style: .openAI)
        let replay = try chatMessages(for: turn, endpoint: gemini)
        #expect(replay.first?["reasoning_content"] == nil)
    }

    private func assistantTurn(from decoder: ToolStreamDecoder) throws -> ModelTurn {
        var calls: [ActionCall] = [], items: [ActionValue]?
        for event in try decoder.finish() {
            if case .toolCall(let call) = event { calls.append(call) }
            if case .providerItems(.openAI, let values) = event { items = values }
        }
        let turn = ModelTurn(role: .assistant, toolCalls: calls, providerFormat: .openAI, providerItems: items)
        return try JSONDecoder().decode(ModelTurn.self, from: JSONEncoder().encode(turn))
    }

    private func chatMessages(for turn: ModelTurn, endpoint: ProxyEndpoint) throws -> [[String: Any]] {
        let results = turn.toolCalls.map { ActionResult(callID: $0.id, content: .string("OK")) }
        let request = ModelRequest(messages: [turn, ModelTurn(role: .tool, toolResults: results)])
        let data = try ModelRequestBody.encode(request, endpoint: endpoint, supportsSummaryByDefault: false)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(body["messages"] as? [[String: Any]])
    }

    @Test(.timeLimit(.minutes(1))) func transportBoundsUnterminatedNonDataLines() async {
        let (provider, session) = provider(path: "oversized")
        defer { session.invalidateAndCancel() }
        do {
            for try await _ in provider.stream([ModelTurn(role: .user, content: "hello")]) {}
            Issue.record("An oversized unterminated comment must fail")
        } catch {
            #expect(error.localizedDescription.contains("line exceeds 1 MiB"))
        }
    }

    @Test func lineFramingPreservesFragmentedUnicodeCRLFAndFinalLine() throws {
        var lines = SSELineBuffer()
        var output: [String] = []
        for byte in Data("data: café 🗡️\r\n: comment\nlast".utf8) {
            output += try lines.append(Data([byte]))
        }
        #expect(output == ["data: café 🗡️", ": comment"])
        #expect(lines.finish() == "last")
        #expect(lines.finish() == nil)
        #expect(try lines.append(Data("reused\n".utf8)) == ["reused"])
    }

    @Test func credentialedRedirectsStayOnTheOriginalOrigin() {
        let original = URL(string: "https://example.test/v1")!
        #expect(
            ModelRedirectPolicy.allows(
                from: original, to: URL(string: "https://example.test:443/v2")))
        for address in [
            "http://example.test/v2", "https://elsewhere.test/v2", "https://example.test:8443/v2",
            "https://user:pass@example.test/v2",
        ] {
            #expect(!ModelRedirectPolicy.allows(from: original, to: URL(string: address)))
        }
        #expect(!ModelRedirectPolicy.allows(from: nil, to: original))
    }
    private func provider(path: String) -> (ProxyModelProvider, URLSession) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModelFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        return (
            ProxyModelProvider(
                endpoint: .init(
                    baseURL: "https://sting.invalid/" + path, model: "fixture", style: .openAI,
                    apiKey: "fixture-secret"), session: session), session
        )
    }

    @Test func streamsSplitModelResponsesThroughThePlatformTransport() async throws {
        let (provider, session) = provider(path: "success")
        defer { session.invalidateAndCancel() }
        var text = ""
        for try await event in provider.stream([ModelTurn(role: .user, content: "hello")]) {
            if case .text(let delta) = event { text += delta }
        }
        #expect(text == "Hello 🗡️")
    }

    @Test func transportRejectsTruncatedTurns() async {
        let (provider, session) = provider(path: "truncated")
        defer { session.invalidateAndCancel() }
        do {
            for try await _ in provider.stream([ModelTurn(role: .user, content: "hello")]) {}
            Issue.record("A disconnected model stream must fail")
        } catch { #expect(error.localizedDescription.contains("before a complete turn")) }
    }

    @Test func transportPreservesHTTPFailuresAndRedactsTheAPIKey() async {
        let (provider, session) = provider(path: "failure")
        defer { session.invalidateAndCancel() }
        do {
            for try await _ in provider.stream([ModelTurn(role: .user, content: "hello")]) {}
            Issue.record("HTTP 401 must fail")
        } catch {
            #expect(error.localizedDescription.contains("HTTP 401"))
            #expect(error.localizedDescription.contains("[redacted]"))
            #expect(!error.localizedDescription.contains("fixture-secret"))
        }
    }
}
