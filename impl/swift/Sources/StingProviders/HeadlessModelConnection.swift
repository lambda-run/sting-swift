import Foundation
import StingProtocol

/// Explicitly opted-in, per-process credentials. Nothing is persisted to the
/// workspace or copied into the application bundle.
public struct HeadlessModelConnection: Sendable {
    public let id: String
    public let model: String
    private let baseURL: String
    private let style: ProviderFormat
    private let authentication: ModelAuthentication
    private let source: CredentialSource

    private enum CredentialSource: Sendable {
        case value(String)
        case file(String)
        func read() throws -> String {
            let text: String
            switch self {
            case .value(let value): text = value
            case .file(let path):
                do {
                    let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
                    defer { try? handle.close() }
                    let data = try handle.read(upToCount: 65_537) ?? Data()
                    guard data.count <= 65_536, let value = String(data: data, encoding: .utf8)
                    else {
                        throw WorkspaceError.invalid("Invalid credential file")
                    }
                    text = value
                } catch {
                    throw WorkspaceError.invalid(
                        "Could not read the provider credential file. Use a readable UTF-8 file containing only the credential."
                    )
                }
            }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.utf8.count <= 65_536,
                !value.contains(where: { $0.isWhitespace || $0.isNewline })
            else {
                throw WorkspaceError.invalid(
                    "The provider credential must be one non-empty token, without a Bearer prefix.")
            }
            return value
        }
    }

    public static func load(arguments: [String], environment: [String: String]) throws -> Self? {
        func option(_ name: String) throws -> String? {
            let indices = arguments.indices.filter { arguments[$0] == name }
            guard indices.count <= 1 else {
                throw WorkspaceError.invalid("Specify \(name) only once.")
            }
            guard let index = indices.first else { return nil }
            guard arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("--"),
                !arguments[index + 1].isEmpty
            else {
                throw WorkspaceError.invalid("\(name) requires a value.")
            }
            return arguments[index + 1]
        }
        let provider = try option("--model-provider"), explicitModel = try option("--model")
        guard let provider else {
            guard explicitModel == nil else {
                throw WorkspaceError.invalid(
                    "--model requires --model-provider openai, claude or morph.")
            }
            return nil
        }
        let prefix: String, id: String, baseURL: String, style: ProviderFormat
        switch provider {
        case "openai":
            prefix = "OPENAI"
            id = "OpenAI"
            baseURL = OfficialModelEndpoint.openAI
            style = .responses
        case "claude":
            prefix = "ANTHROPIC"
            id = "Claude"
            baseURL = OfficialModelEndpoint.anthropic
            style = .anthropic
        case "morph":
            prefix = "MORPH"
            id = ConnectionPreset.morph.title
            baseURL = OfficialModelEndpoint.morph
            style = ConnectionPreset.morph.format
        default: throw WorkspaceError.invalid("Choose --model-provider openai, claude or morph.")
        }
        let defaultModel = provider == "morph" ? ConnectionPreset.morph.defaultModel : nil
        let model = (explicitModel ?? environment[prefix + "_MODEL"] ?? defaultModel ?? "")
            .trimmingCharacters(
                in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw WorkspaceError.invalid(
                "Set --model or \(prefix)_MODEL to a model available to your account.")
        }
        let names = ["_API_KEY", "_API_KEY_FILE", "_ACCESS_TOKEN", "_ACCESS_TOKEN_FILE"].map {
            prefix + $0
        }
        let supplied = names.filter {
            !(environment[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard supplied.count == 1, let name = supplied.first, let value = environment[name] else {
            throw WorkspaceError.invalid(
                "Set exactly one of \(names.joined(separator:", ")). Credentials belong to your own provider account."
            )
        }
        let source: CredentialSource = name.hasSuffix("_FILE") ? .file(value) : .value(value)
        _ = try source.read()
        return Self(
            id: id, model: model, baseURL: baseURL, style: style,
            authentication: name.contains("_ACCESS_TOKEN") ? .bearerToken : .apiKey, source: source)
    }

    public func endpoint() throws -> ProxyEndpoint {
        .init(
            baseURL: baseURL, model: model, style: style, apiKey: try source.read(),
            authentication: authentication)
    }
    public func provider() -> any ModelProvider { CredentialFileModelProvider(connection: self) }
}

/// Re-read mounted credentials before each request so a secret manager or OIDC
/// token-exchange process can rotate a file without restarting the daemon.
private struct CredentialFileModelProvider: ModelProvider {
    let connection: HeadlessModelConnection
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let provider = ProxyModelProvider(endpoint: try connection.endpoint())
                    for try await event in provider.stream(request) { continuation.yield(event) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }
}
