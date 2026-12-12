import Foundation
import StingProtocol

package enum WebFetch {
    private static let limit = 16_384
    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void) {
            // A different destination requires its own visible, authorized call.
            completionHandler(nil)
        }
    }

    private static func url(_ arguments: [String: ActionValue]) throws -> URL {
        guard let raw = arguments["url"]?.string, raw.utf8.count <= 8192,
            let url = URL(string: raw), url.scheme?.lowercased() == "https",
            url.host?.isEmpty == false, url.user == nil, url.password == nil
        else { throw WorkspaceError.secureFetchURLRequired }
        return url
    }

    package static func register(in registry: ActionRegistry,
        configuration: URLSessionConfiguration = .ephemeral) async throws {
        try await registry.register(ActionSpec(name: BuiltinAction.webFetch.rawValue,
            description: "GET an HTTPS URL. Returns HTTP status, retrieval time, and bounded text or JSON. Use a source timestamp when reporting live data.",
            effect: .network, fields: ["url": .string]), validate: { args, _ in
                _ = try url(args)
            }) { args, _ in
                let target = try url(args)
                let session = URLSession(configuration: configuration, delegate: RedirectPolicy(), delegateQueue: nil)
                defer { session.invalidateAndCancel() }
                var request = URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
                request.httpShouldHandleCookies = false
                let agent = target.host?.lowercased() == "query1.finance.yahoo.com" ? "Mozilla/5.0" : "Sting/1.0"
                request.setValue(agent, forHTTPHeaderField: "User-Agent")
                request.setValue("application/json, text/*, */*;q=0.1", forHTTPHeaderField: "Accept")
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw WorkspaceError.fetchResponseMissing
                }
                guard (200..<300).contains(http.statusCode) else {
                    throw WorkspaceError.fetchHTTPFailure(url: target.absoluteString, status: http.statusCode)
                }
                var body = Data(), truncated = false
                for try await byte in bytes {
                    if body.count == limit { truncated = true; break }
                    body.append(byte)
                }
                return .object(["url": .string(target.absoluteString), "status": .number(Double(http.statusCode)),
                    "fetchedAt": .string(Date().ISO8601Format()), "truncated": .bool(truncated),
                    "body": .string(String(decoding: body, as: UTF8.self))])
            }
    }
}
