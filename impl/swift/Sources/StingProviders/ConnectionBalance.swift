import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private final class BalanceRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(
            ModelRedirectPolicy.allows(from: task.originalRequest?.url, to: request.url)
                ? request : nil)
    }
}

/// Account keys are sent only to the exact documented provider origin.
public struct ConnectionBalance: Sendable {
    public let remaining: Double
    public let limit: Double?
    public let detail: String
    public static func load(endpoint: ProxyEndpoint, session: URLSession? = nil) async throws
        -> Self?
    {
        guard let url = URL(string: endpoint.baseURL), url.scheme == "https",
            url.host == "openrouter.ai", url.port == nil || url.port == 443,
            url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "api/v1"
        else { return nil }
        let client =
            session
            ?? URLSession(
                configuration: .ephemeral, delegate: BalanceRedirectPolicy(), delegateQueue: nil)
        defer { if session == nil { client.finishTasksAndInvalidate() } }
        struct Key: Decodable {
            let limit: Double?
            let limit_remaining: Double?
            let limit_reset: String?
        }
        struct Envelope<T: Decodable>: Decodable { let data: T }
        var request = try endpoint.request("key")
        request.timeoutInterval = 15
        let (data, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
        let key = try JSONDecoder().decode(Envelope<Key>.self, from: data).data
        if let remaining = key.limit_remaining, remaining.isFinite, remaining >= 0 {
            return Self(
                remaining: remaining, limit: key.limit,
                detail: key.limit_reset.map { "Key limit · " + $0 } ?? "Key spending limit")
        }
        struct Credits: Decodable {
            let total_credits: Double
            let total_usage: Double
        }
        request = try endpoint.request("credits")
        request.timeoutInterval = 15
        let (creditsData, creditsResponse) = try await client.data(for: request)
        guard let http = creditsResponse as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }
        let credits = try JSONDecoder().decode(Envelope<Credits>.self, from: creditsData).data
        let remaining = credits.total_credits - credits.total_usage
        guard remaining.isFinite else { return nil }
        return Self(remaining: max(0, remaining), limit: nil, detail: "Account credits")
    }
}
