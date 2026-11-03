import Foundation
import StingProtocol

public typealias ChatTurn = ModelTurn
public struct ModelRequest:Sendable {
    public let messages:[ModelTurn]
    public let tools:[ActionSpec]
    public let options:InferenceOptions
    public init(messages:[ModelTurn],tools:[ActionSpec]=[],options:InferenceOptions=InferenceOptions()) { self.messages=messages; self.tools=tools; self.options=options }
}
public enum ModelEvent: Sendable {
    case text(String)
    case usage(input: Int, output: Int)
    case toolCall(ActionCall)
    case providerItems(format:ProviderFormat,items:[ActionValue])
}
public protocol ModelProvider: Sendable {
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error>
    func stream(_ request:ModelRequest)->AsyncThrowingStream<ModelEvent,Error>
    var supportsTools:Bool { get }
}
public extension ModelProvider {
    var supportsTools:Bool { false }
    func stream(_ request:ModelRequest)->AsyncThrowingStream<ModelEvent,Error> { stream(request.messages) }
}
public typealias ProxyStyle = ProviderFormat

/// Credentials are provided by the Keychain-backed connection vault. They never enter the workspace snapshot.
public struct ProxyEndpoint: Sendable {
    public var baseURL: String
    public var model: String
    public var style: ProxyStyle
    public var apiKey: String
    public init(baseURL: String, model: String, style: ProxyStyle, apiKey: String = "") {
        self.baseURL = baseURL; self.model = model; self.style = style; self.apiKey = apiKey
    }
    public func url(_ path: String) throws -> URL {
        guard let url = URL(string: baseURL), let host = url.host,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host)) else {
            throw WorkspaceError.invalid("Use an HTTPS endpoint or an HTTP proxy on localhost, without credentials in the URL.")
        }
        return url.appendingPathComponent(path)
    }
    public func request(_ path: String) throws -> URLRequest {
        var request = URLRequest(url: try url(path)); request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
            if style == .anthropic { request.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
        }
        if style == .anthropic { request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") }
        return request
    }
}

public struct ProxyModelProvider: ModelProvider {
    public var supportsTools:Bool { true }
    let endpoint: ProxyEndpoint
    let session: URLSession
    public init(endpoint: ProxyEndpoint, session: URLSession = .shared) { self.endpoint = endpoint; self.session = session }

    public func models() async throws -> [String] { try await catalog().map(\.id) }
    public func catalog() async throws -> [ModelDescriptor] {
        let (data,response)=try await session.data(for:endpoint.request("models"))
        try Self.check(response)
        return try ModelDescriptor.decodeCatalog(data,endpoint:endpoint)
    }

    public func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages:messages))
    }
    public func stream(_ modelRequest:ModelRequest)->AsyncThrowingStream<ModelEvent,Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard !endpoint.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw WorkspaceError.invalid("Enter a model ID") }
                    let path = endpoint.style == .responses ? "responses":(endpoint.style == .openAI ? "chat/completions" : "messages")
                    var request = try endpoint.request(path)
                    request.httpMethod = "POST"
                    request.httpBody = try ModelRequestBody.encode(modelRequest,model:endpoint.model,style:endpoint.style)
                    let (bytes, response) = try await session.bytes(for: request)
                    try Self.check(response)
                    var decoder=ToolStreamDecoder(style:endpoint.style)
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { decoder.markDone(); break }
                        for event in try decoder.consume(Data(payload.utf8)) { continuation.yield(event) }
                    }
                    for event in try decoder.finish() { continuation.yield(event) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    public static func decodeEvent(_ data: Data, style: ProxyStyle) throws -> [ModelEvent] {
        guard let event = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        if event[ModelField.error.rawValue] != nil { throw WorkspaceError.invalid("The proxy returned a model error. Check the model, credentials and proxy logs.") }
        var result: [ModelEvent] = []
        if style == .responses {
            let kind=(event[ModelField.type.rawValue] as? String).flatMap(ModelStreamEvent.init(rawValue:))
            if kind == .responseFailed || kind == .responseIncomplete || kind == .error { throw WorkspaceError.invalid("The model request did not complete. Check your ChatGPT usage and connection.") }
            if kind == .responseOutputTextDelta, let text=event[ModelField.delta.rawValue] as? String { result.append(.text(text)) }
            if let response=event[ModelField.response.rawValue] as? [String:Any],let usage=response[ModelField.usage.rawValue] as? [String:Any] {
                result.append(.usage(input:usage[ModelField.inputTokens.rawValue] as? Int ?? 0,output:usage[ModelField.outputTokens.rawValue] as? Int ?? 0))
            }
        } else if style == .openAI {
            if let choices = event[ModelField.choices.rawValue] as? [[String: Any]], let delta = choices.first?[ModelField.delta.rawValue] as? [String: Any], let text = delta[ModelField.content.rawValue] as? String { result.append(.text(text)) }
            if let usage = event[ModelField.usage.rawValue] as? [String: Any] {
                result.append(.usage(input: usage[ModelField.promptTokens.rawValue] as? Int ?? 0, output: usage[ModelField.completionTokens.rawValue] as? Int ?? 0))
            }
        } else {
            if let delta = event[ModelField.delta.rawValue] as? [String: Any], let text = delta[ModelField.text.rawValue] as? String { result.append(.text(text)) }
            if let message = event[ModelField.message.rawValue] as? [String: Any], let usage = message[ModelField.usage.rawValue] as? [String: Any] {
                result.append(.usage(input: usage[ModelField.inputTokens.rawValue] as? Int ?? 0, output: usage[ModelField.outputTokens.rawValue] as? Int ?? 0))
            }
            if let usage = event[ModelField.usage.rawValue] as? [String: Any] { result.append(.usage(input: usage[ModelField.inputTokens.rawValue] as? Int ?? 0, output: usage[ModelField.outputTokens.rawValue] as? Int ?? 0)) }
        }
        return result
    }
    private static func check(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw WorkspaceError.invalid("Proxy request failed (HTTP \(status)). Check the endpoint, credentials and model.")
        }
    }
}
