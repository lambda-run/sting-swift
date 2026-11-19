import Foundation
import Testing
import StingProviders
import StingProtocol
import StingRuntime

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let anthropic = request.url!.path.hasSuffix("/messages")
        let responses = request.url!.path.hasSuffix("/responses")
        let body =
            responses
            ? """
            data: {"type":"response.output_text.delta","delta":"Hello ChatGPT ✓"}

            data: {"type":"response.completed","response":{"usage":{"input_tokens":5,"output_tokens":3}}}

            """
            : anthropic
                ? """
                data: {"type":"message_start","message":{"usage":{"input_tokens":5,"output_tokens":0}}}

                data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello Claude ✓"}}

                data: {"type":"message_delta","usage":{"output_tokens":3}}

                data: {"type":"message_stop"}

                """
                : """
                data: {"choices":[{"delta":{"content":"Hello ChatGPT ✓"}}]}

                data: {"choices":[],"usage":{"prompt_tokens":5,"completion_tokens":3}}

                data: [DONE]

                """
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct ProxyTests {
    @Test(arguments: [ProxyStyle.openAI, ProxyStyle.anthropic, ProxyStyle.responses])
    func streamsBothProxyProtocols(style: ProxyStyle) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = ProxyModelProvider(
            endpoint: ProxyEndpoint(
                baseURL: "https://fixture.invalid/v1", model: "fixture", style: style),
            session: session)
        var text = ""
        var tokens = 0
        for try await event in provider.stream([ChatTurn(role: .user, content: "test")]) {
            switch event {
            case .text(let value): text += value
            case .usage(let input, let output): tokens += input + output
            case .toolCall, .providerItems, .connectionUsage: break
            }
        }
        #expect(text == (style == .anthropic ? "Hello Claude ✓" : "Hello ChatGPT ✓"))
        #expect(tokens == 8)
    }

    @Test func rejectsCredentialsAndInsecureRemoteURLs() {
        for base in [
            "http://remote.example/v1", "https://user:secret@example.com/v1",
            "https://example.com/v1?key=secret",
        ] {
            #expect(throws: (any Error).self) {
                try ProxyEndpoint(baseURL: base, model: "x", style: .openAI).url("models")
            }
        }
    }

    @Test func retainsModelOutputAndUsageInTree() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let engine = try WorkspaceEngine()
        let provider = ProxyModelProvider(
            endpoint: ProxyEndpoint(
                baseURL: "https://fixture.invalid/v1", model: "fixture", style: .openAI),
            session: session)
        await engine.configureModel(id: "ChatGPT", provider: provider)
        let id = try #require(
            await engine.send(
                .send(
                    parentID: await engine.snapshot().primaryWorkspace!.id, text: "Hello",
                    providerID: "ChatGPT")))
        for _ in 0..<100 {
            let node = await engine.snapshot().node(id)
            if node?.status == .complete { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let node = try #require(await engine.snapshot().node(id))
        #expect(node.content.text == "Hello ChatGPT ✓")
        #expect(node.metrics.tokens == 8)
        #expect(node.status == .complete)
        let serialized = try WireCodec.encoder().encode(await engine.snapshot())
        #expect(!String(decoding: serialized, as: UTF8.self).contains("Authorization"))
    }
}
