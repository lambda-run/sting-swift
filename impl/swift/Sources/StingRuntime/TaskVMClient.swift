import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
import StingProtocol

struct TaskVMClient: Sendable {
    let provider: TaskVMProvider
    private let key: String
    private let session: URLSession

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }

    private static let session = URLSession(
        configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)

    init(provider: TaskVMProvider, key: String, session: URLSession? = nil) {
        self.provider = provider
        self.key = key
        self.session = session ?? Self.session
    }

    static func environmentConnections() -> [TaskVMProvider: Self] {
        let environment = ProcessInfo.processInfo.environment
        return Dictionary(uniqueKeysWithValues: TaskVMProvider.allCases.compactMap { provider in
            guard let key = environment[provider.rawValue.uppercased() + "_API_KEY"], !key.isEmpty else { return nil }
            return (provider, Self(provider: provider, key: key))
        })
    }

    private var collection: String {
        switch provider {
        case .freestyle: "https://api.freestyle.sh/v5/vms"
        case .boat: "https://boat.dev/api/v1/sandboxes"
        }
    }

    func create(runID: String) async throws -> TaskVMLease {
        let name = "sting-" + runID.lowercased()
        let id: String
        switch provider {
        case .freestyle:
            _ = try await request("POST", body: [
                "slug": name, "ttlSeconds": 3600, "maxRunSeconds": 3600,
                "firewall": ["rules": []],
            ])
            id = name
        case .boat:
            let data = try await request("POST", body: [
                "name": name, "ttlSeconds": 3600, "noEnv": true, "snapshots": false,
                "visibility": "private", "network": ["mode": "deny", "inbound": "boat-only"],
            ], headers: ["Idempotency-Key": name])
            id = try JSONDecoder().decode(SandboxEnvelope.self, from: data).sandbox.id
        }
        guard !id.isEmpty, id.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { throw WorkspaceError.invalidVMID(name) }
        return TaskVMLease(client: self, id: id)
    }

    func waitUntilReady(id: String) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        repeat {
            let data = try await request("GET", path: "/" + id, timeout: 12)
            let status: String?
            switch provider {
            case .freestyle: status = try JSONDecoder().decode(Sandbox.self, from: data).state
            case .boat: status = try JSONDecoder().decode(SandboxEnvelope.self, from: data).sandbox.state
            }
            switch status {
            case "running", "ready", "idle": return
            case "error", "failed", "stopped", "paused", "archived", "deleted":
                throw WorkspaceError.unexpectedVMState(provider: provider.title, id: id, state: status)
            default: try await Task.sleep(for: .seconds(1))
            }
        } while ContinuousClock.now < deadline
        throw WorkspaceError.vmReadinessTimedOut(provider: provider.title, id: id)
    }

    func execute(id: String, command: String) async throws -> ActionValue {
        let data: Data
        let output: CommandOutput
        switch provider {
        case .freestyle:
            data = try await request("POST", path: "/" + id + "/exec-await",
                body: ["command": command, "timeoutMs": 60_000], timeout: 75)
            output = try JSONDecoder().decode(CommandOutput.self, from: data)
        case .boat:
            data = try await request("POST", path: "/" + id + "/commands",
                body: ["command": command, "timeoutSeconds": 60], timeout: 130)
            output = try JSONDecoder().decode(CommandOutput.self, from: data)
        }
        let code = provider == .freestyle ? output.statusCode : output.exitCode
        let stdout = output.stdout ?? "", stderr = output.stderr ?? ""
        let limit = 32_768
        return .object([
            "exitCode": code.map { .number(Double($0)) } ?? .null,
            "timedOut": .bool(output.timedOut ?? (code == nil && provider == .freestyle)),
            "stdout": .string(String(decoding: stdout.utf8.prefix(limit), as: UTF8.self)),
            "stderr": .string(String(decoding: stderr.utf8.prefix(limit), as: UTF8.self)),
            "truncated": .bool(stdout.utf8.count > limit || stderr.utf8.count > limit
                || output.stdoutTruncated == true || output.stderrTruncated == true),
        ])
    }

    func destroy(id: String) async throws {
        let headers = provider == .boat ? ["X-Ascii-Confirm-Delete": id] : [:]
        _ = try await request("DELETE", path: "/" + id, headers: headers, allowNotFound: true)
    }

    private func request(
        _ method: String, path: String = "", body: [String: Any]? = nil,
        headers: [String: String] = [:], timeout: TimeInterval = 45, allowNotFound: Bool = false
    ) async throws -> Data {
        var request = URLRequest(url: URL(string: collection + path)!, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw WorkspaceError.invalidVMHTTPResponse(provider.title)
        }
        guard (200..<300).contains(http.statusCode) || (allowNotFound && http.statusCode == 404) else {
            throw WorkspaceError.vmHTTPRequestFailed(provider: provider.title, status: http.statusCode, method: method, path: path)
        }
        return data
    }

    private struct SandboxEnvelope: Decodable { let sandbox: Sandbox }
    private struct Sandbox: Decodable {
        let id: String
        let state: String?
    }
    private struct CommandOutput: Decodable {
        let statusCode: Int?
        let exitCode: Int?
        let timedOut: Bool?
        let stdout: String?
        let stderr: String?
        let stdoutTruncated: Bool?
        let stderrTruncated: Bool?
    }
}

struct TaskVMLease: Sendable {
    let client: TaskVMClient
    let id: String
}
