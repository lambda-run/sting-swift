import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
import Testing
import StingProtocol
import StingProviders

private final class MorphFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "api.morphllm.com"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.path == "/v1/models" {
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-morph")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let body = #"{"data":[{"id":"new-model"},{"id":"new-model "},{"id":" "},{"id":"other"}]}"#
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        #expect(request.url?.absoluteString == "https://api.morphllm.com/v1/responses")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-morph")
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let body = """
            data: {"type":"response.output_text.delta","delta":"OK"}

            data: {"type":"response.completed","response":{"usage":{"input_tokens":8,"output_tokens":1}}}

            """
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct MorphConnectionTests {
    @Test func morphCatalogUsesProviderIDsWithoutDuplicates() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MorphFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let endpoint = ProxyEndpoint(baseURL: try #require(ConnectionPreset.morph.baseURL),
            model: "saved-model", style: .responses, apiKey: "fixture-morph")
        #expect(endpoint.suggestedModelIDs.isEmpty)
        #expect(ConnectionPreset.morph.defaultModel == nil)
        let provider = ProxyModelProvider(endpoint: endpoint, session: session)
        #expect(try await provider.models() == ["new-model", "other"])
    }

    @Test func morphRequiresExplicitOptInAndKeepsOtherProvidersExplicit() throws {
        #expect(
            try HeadlessModelConnection.load(
                arguments: [], environment: ["MORPH_API_KEY": "fixture-morph"]) == nil)
        for provider in ["openai", "claude"] {
            #expect(throws: WorkspaceError.self) {
                try HeadlessModelConnection.load(
                    arguments: ["--model-provider", provider],
                    environment: ["MORPH_API_KEY": "fixture-morph"])
            }
        }
        #expect(throws: WorkspaceError.self) {
            try HeadlessModelConnection.load(
                arguments: ["--model-provider", "morph"], environment: [:])
        }
    }

    @Test func modelPrecedenceAndCredentialIsolation() throws {
        let environment = ["MORPH_API_KEY": "fixture-morph", "OPENAI_API_KEY": "fixture-other"]
        let arguments = ["--model-provider", "morph"]
        let connection = try #require(
            try HeadlessModelConnection.load(
                arguments: arguments, environment: environment))
        #expect(connection.id == "Morph")
        #expect(connection.model == "morph-kimik31")
        #expect(try connection.endpoint().style == .responses)
        #expect(try connection.endpoint().apiKey == "fixture-morph")
        var override = environment
        override["MORPH_MODEL"] = "morph-dsv41flash"
        #expect(
            try HeadlessModelConnection.load(
                arguments: arguments, environment: override)?.model == "morph-dsv41flash")
        #expect(
            try HeadlessModelConnection.load(
                arguments: arguments + ["--model", "morph-dsv41flash-1017"],
                environment: override)?.model == "morph-dsv41flash-1017")
        override["MORPH_MODEL"] = " "
        #expect(throws: WorkspaceError.self) {
            try HeadlessModelConnection.load(arguments: arguments, environment: override)
        }
        override["MORPH_API_KEY_FILE"] = "/unused/fixture"
        #expect(throws: WorkspaceError.self) {
            try HeadlessModelConnection.load(arguments: arguments, environment: override)
        }
    }

    @Test(arguments: ["morph-kimik31", "morph-dsv41flash", "morph-dsv41flash-1017"])
    func modelsUseResponsesTransport(model: String) async throws {
        let connection = try #require(
            try HeadlessModelConnection.load(
                arguments: ["--model-provider", "morph", "--model", model],
                environment: ["MORPH_API_KEY": "fixture-morph"]))
        let endpoint = try connection.endpoint()
        let request = ModelRequest(messages: [.init(role: .user, content: "Reply with exactly: OK")]
        )
        let body = try #require(
            try JSONSerialization.jsonObject(
                with: ModelRequestBody.encode(request, model: endpoint.model, style: endpoint.style)
            )
                as? [String: Any])
        #expect(body["model"] as? String == model)
        #expect(body["input"] != nil && body["messages"] == nil)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MorphFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var text = "", tokens = 0
        for try await event in ProxyModelProvider(endpoint: endpoint, session: session).stream(
            request)
        {
            switch event {
            case .text(let delta): text += delta
            case .usage(let input, let output): tokens += input + output
            default: break
            }
        }
        #expect(text == "OK")
        #expect(tokens == 9)
    }
}
