import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
import Testing
import StingProviders

private final class BalanceFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(
            self,
            didLoad: Data(
                #"{"data":{"limit":25,"limit_remaining":18.5,"limit_reset":"monthly"}}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
struct ConnectionBalanceTests {
    @Test func readsProviderLimitWithoutConfusingItWithTokenUsage() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BalanceFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let value = try await ConnectionBalance.load(
            endpoint: .init(
                baseURL: "https://openrouter.ai/api/v1", model: "fixture", style: .openAI,
                apiKey: "fixture"), session: session)
        #expect(value?.remaining == 18.5)
        #expect(value?.limit == 25)
        #expect(value?.detail == "Key limit · monthly")
    }
    @Test func refusesLookalikeAndUnrelatedEndpoints() async throws {
        for endpoint in [
            "https://openrouter.ai.invalid/api/v1", "https://example.com/api/v1",
            "https://openrouter.ai/other",
        ] {
            let value = try await ConnectionBalance.load(
                endpoint: .init(
                    baseURL: endpoint, model: "fixture", style: .openAI, apiKey: "fixture"))
            #expect(value == nil)
        }
    }
}
