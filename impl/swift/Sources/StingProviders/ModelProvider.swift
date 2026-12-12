import Foundation
import StingProtocol
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
#if canImport(os)
    import os
#endif

private enum ModelRequestDiagnostic {
    static let invalidEndpoint = "Use an HTTPS endpoint or an HTTP proxy on localhost, without credentials in the URL."
    static let missingHeaders = "Model response has no HTTP headers"
    static let checkConnection = "Check the model, credentials and connection."
    static func proxyFailure(_ status: Int) -> String {
        "Proxy request failed (HTTP \(status)). Check the endpoint, credentials and model."
    }
}

public typealias ChatTurn = ModelTurn
public struct ModelRequest: Sendable {
    public let messages: [ModelTurn]
    public let tools: [ActionSpec]
    public let options: InferenceOptions
    public var requestsThinkingSummary = false
    package var reviewsAgentProgress = false
    public init(
        messages: [ModelTurn], tools: [ActionSpec] = [],
        options: InferenceOptions = InferenceOptions()
    ) {
        self.messages = messages
        self.tools = tools
        self.options = options
    }
}
public enum ModelEvent: Sendable {
    case connectionUsage(ConnectionUsage)
    case localModelPrompt(LocalModelPrompt)
    case agentRoundPrompt(AgentRoundPrompt)
    case decodeRate(Double)
    case text(String)
    case thinkingSummary(String)
    case thinkingSummaryEnded
    case usage(input: Int, output: Int)
    case toolCall(ActionCall)
    case providerItems(format: ProviderFormat, items: [ActionValue])
}
public protocol ModelProvider: Sendable {
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error>
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error>
    var supportsTools: Bool { get async }
    var modelID: String? { get }
}
public extension ModelProvider {
    var supportsTools: Bool { false }
    var modelID: String? { nil }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(request.messages)
    }
}
public typealias ProxyStyle = ProviderFormat

/// Credentials are provided by the Keychain-backed connection vault. They never enter the workspace snapshot.
public struct ProxyEndpoint: Sendable {
    private static let localModelHeaders = [
        "Accept": "*/*",
        "Accept-Language": "en-GB,en-US;q=0.9,en;q=0.8",
        "DNT": "1",
        "Priority": "u=1, i",
        "Sec-CH-UA": #""Chromium";v="158", "Not.A/Brand";v="24", "Google Chrome";v="158""#,
        "Sec-CH-UA-Mobile": "?0",
        "Sec-CH-UA-Platform": #""macOS""#,
        "Sec-Fetch-Dest": "empty",
        "Sec-Fetch-Mode": "cors",
        "Sec-Fetch-Site": "same-origin",
        "Sec-GPC": "1",
        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36",
    ]

    public var baseURL: String
    public var model: String
    public var style: ProxyStyle
    public var apiKey: String
    public var authentication: ModelAuthentication
    var chatDialect: ChatCompletions.Dialect? { .init(endpoint: self) }
    public init(
        baseURL: String, model: String, style: ProxyStyle, apiKey: String = "",
        authentication: ModelAuthentication = .apiKey
    ) {
        self.baseURL = baseURL
        self.model = model
        self.style = style
        self.apiKey = apiKey
        self.authentication = authentication
    }
    public func url(_ path: String) throws -> URL {
        guard let url = URL(string: baseURL), let host = url.host,
            url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
            url.scheme == "https"
                || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host))
        else {
            throw WorkspaceError.invalid(
                ModelRequestDiagnostic.invalidEndpoint
            )
        }
        return url.appendingPathComponent(path)
    }
    public func request(_ path: String) throws -> URLRequest {
        let url = try url(path)
        var request = URLRequest(url: url)
        request.timeoutInterval = 90
        request.setValue(ModelHTTP.json, forHTTPHeaderField: ModelHTTP.contentType)
        if style == .chatJimmy {
            // URLSession sets Host (or HTTP/2 :authority) from the URL.
            for (name, value) in Self.localModelHeaders { request.setValue(value, forHTTPHeaderField: name) }
            if var origin = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                origin.path = ""
                if let authority = origin.string {
                    request.setValue(authority, forHTTPHeaderField: "Origin")
                    request.setValue(authority + "/", forHTTPHeaderField: "Referer")
                }
            }
        }
        if !apiKey.isEmpty && style != .chatJimmy {
            request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
            if style == .anthropic, authentication == .apiKey {
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            }
        }
        if style == .anthropic {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        return request
    }
}

public struct ProxyModelProvider: ModelProvider {
    public var supportsTools: Bool { true }
    public var modelID: String? { endpoint.model }
    let endpoint: ProxyEndpoint
    let session: URLSession
    public init(endpoint: ProxyEndpoint, session: URLSession = .shared) {
        self.endpoint = endpoint
        self.session = session
    }

    private enum Route: String {
        case models, chat, responses, messages
        case completions = "chat/completions"
    }
    private static let endOfStream = "[DONE]"
    public func models() async throws -> [String] { try await catalog().map(\.id) }
    public func catalog() async throws -> [ModelDescriptor] {
        if endpoint.style == .chatJimmy { return endpoint.suggestedModelIDs.map { ModelDescriptor(id: $0) } }
        let (data, response) = try await session.data(for: endpoint.request(Route.models.rawValue))
        try check(response, body: data)
        return try ModelDescriptor.decodeCatalog(data, endpoint: endpoint)
    }

    public func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    public func stream(_ modelRequest: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var decoder = ToolStreamDecoder(endpoint: endpoint)
                defer {
                    #if canImport(os)
                        Logger(subsystem: "run.lambda.sting.prototype", category: "model-stream")
                            .debug("\(decoder.diagnosticSummary,privacy:.public)")
                    #endif
                }
                do {
                    guard !endpoint.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    else { throw WorkspaceError.modelIDRequired }
                    if endpoint.style == .chatJimmy {
                        var usage = ChatJimmyReply.Usage()
                        var correction: String?
                        while true {
                            try Task.checkCancellation()
                            var request = try endpoint.request(Route.chat.rawValue)
                            request.httpMethod = ModelHTTP.post
                            var prompt: LocalModelPrompt?
                            request.httpBody = try ModelRequestBody.encode(modelRequest, model: endpoint.model,
                                style: .chatJimmy, localModelPrompt: &prompt, formatCorrection: correction)
                            if let prompt { continuation.yield(.localModelPrompt(prompt)) }
                            let (data, response) = try await session.data(for: request)
                            try check(response, body: data)
                            do {
                                let events = try ChatJimmyReply.decode(data, request: modelRequest, apiKey: endpoint.apiKey,
                                    usage: &usage) { continuation.yield($0) }
                                for event in events { continuation.yield(event) }
                                break
                            } catch let failure as ModelRequestFailure where correction == nil && failure.rejectedToolReply != nil {
                                correction = LocalModelFunctions.formatCorrection
                            }
                        }
                        continuation.finish()
                        return
                    }
                    let path: Route =
                        endpoint.style == .responses
                        ? .responses
                        : (endpoint.style == .openAI ? .completions : .messages)
                    var request = try endpoint.request(path.rawValue)
                    request.httpMethod = ModelHTTP.post
                    let morphReasoningModel = endpoint.baseURL == OfficialModelEndpoint.morph
                        && ["morph-kimik31", "morph-dsv41flash", "morph-dsv41flash-1017"].contains(endpoint.model)
                    request.httpBody = try ModelRequestBody.encode(
                        modelRequest, endpoint: endpoint,
                        supportsSummaryByDefault: morphReasoningModel
                            || !ModelDescriptor.documented(id: endpoint.model, endpoint: endpoint).efforts.isEmpty)
                    let transport = ModelHTTPStream(
                        request: request, configuration: session.configuration)
                    defer { transport.cancel() }
                    var response: URLResponse?, errorBody = Data(), lines = SSELineBuffer(),
                        done = false
                    responseLoop: for try await event in transport.events {
                        switch event {
                        case .response(let value):
                            response = value
                            decoder.setResponseMetadata(
                                statusCode: (value as? HTTPURLResponse)?.statusCode,
                                requestID: (value as? HTTPURLResponse)?.value(
                                    forHTTPHeaderField: ModelHTTP.requestID))
                        case .data(let data):
                            guard let response else {
                                throw WorkspaceError.invalid(
                                    ModelRequestDiagnostic.missingHeaders)
                            }
                            if !Self.succeeded(response) {
                                errorBody.append(data.prefix(65_536 - errorBody.count))
                                if errorBody.count == 65_536 {
                                    try check(response, body: errorBody)
                                }
                            } else {
                                for line in try lines.append(data) {
                                    if try Self.consume(
                                        line, decoder: &decoder, into: continuation)
                                    {
                                        done = true
                                        break responseLoop
                                    }
                                }
                            }
                        }
                    }
                    guard let response else {
                        throw WorkspaceError.invalid(ModelRequestDiagnostic.missingHeaders)
                    }
                    try check(response, body: errorBody)
                    if !done, let line = lines.finish() {
                        _ = try Self.consume(line, decoder: &decoder, into: continuation)
                    }
                    for event in try decoder.finish() { continuation.yield(event) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private static func consume(
        _ line: String, decoder: inout ToolStreamDecoder,
        into continuation: AsyncThrowingStream<ModelEvent, Error>.Continuation
    ) throws -> Bool {
        try Task.checkCancellation()
        guard line.hasPrefix(ModelHTTP.eventDataPrefix) else { return false }
        let payload = String(line.dropFirst(ModelHTTP.eventDataPrefix.count)).trimmingCharacters(in: .whitespaces)
        if payload == Self.endOfStream {
            decoder.markDone()
            return true
        }
        for event in try decoder.consume(Data(payload.utf8)) { continuation.yield(event) }
        return false
    }

    public static func decodeEvent(
        _ data: Data, style: ProxyStyle, apiKey: String = "", httpStatus: Int? = nil,
        requestID: String? = nil
    ) throws -> [ModelEvent] {
        guard let event = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        if let error = event[ModelField.error.rawValue], !(error is NSNull) {
            throw providerFailure(event, apiKey: apiKey, status: httpStatus, requestID: requestID)
        }
        var result: [ModelEvent] = []
        if style == .responses {
            let kind = (event[ModelField.type.rawValue] as? String).flatMap(
                ModelStreamEvent.init(rawValue:))
            if kind == .responseFailed || kind == .responseIncomplete || kind == .error {
                throw providerFailure(
                    event, apiKey: apiKey, status: httpStatus, requestID: requestID)
            }
            if kind == .responseOutputTextDelta || kind == .responseRefusalDelta,
                let text = event[ModelField.delta.rawValue] as? String
            {
                result.append(.text(text))
            }
            if kind == .responseSummaryDelta, let delta = event[ModelField.delta.rawValue] as? String {
                result.append(.thinkingSummary(delta))
            } else if kind == .responseSummaryDone {
                result.append(.thinkingSummaryEnded)
            }
            if let response = event[ModelField.response.rawValue] as? [String: Any],
                let usage = response[ModelField.usage.rawValue] as? [String: Any]
            {
                result.append(
                    .usage(
                        input: usage[ModelField.inputTokens.rawValue] as? Int ?? 0,
                        output: usage[ModelField.outputTokens.rawValue] as? Int ?? 0))
            }
        } else if style == .openAI {
            if let choices = event[ModelField.choices.rawValue] as? [[String: Any]],
                let delta = choices.first?[ModelField.delta.rawValue] as? [String: Any]
            {
                let summary = delta[ModelField.reasoningContent.rawValue] as? String
                    ?? delta[ModelField.reasoning.rawValue] as? String
                if let summary, !summary.isEmpty {
                    result.append(.thinkingSummary(summary))
                }
                if let text = delta[ModelField.content.rawValue] as? String {
                    result.append(.text(text))
                }
            }
            if let usage = event[ModelField.usage.rawValue] as? [String: Any] {
                result.append(
                    .usage(
                        input: usage[ModelField.promptTokens.rawValue] as? Int ?? 0,
                        output: usage[ModelField.completionTokens.rawValue] as? Int ?? 0))
            }
        } else {
            if let delta = event[ModelField.delta.rawValue] as? [String: Any],
                delta[ModelField.type.rawValue] as? String == ModelStreamEvent.thinkingDelta.rawValue,
                let summary = delta[ModelField.thinking.rawValue] as? String {
                result.append(.thinkingSummary(summary))
            }
            if let delta = event[ModelField.delta.rawValue] as? [String: Any],
                let text = delta[ModelField.text.rawValue] as? String
            {
                result.append(.text(text))
            }
            if let message = event[ModelField.message.rawValue] as? [String: Any],
                let usage = message[ModelField.usage.rawValue] as? [String: Any]
            {
                result.append(
                    .usage(
                        input: usage[ModelField.inputTokens.rawValue] as? Int ?? 0,
                        output: usage[ModelField.outputTokens.rawValue] as? Int ?? 0))
            }
            if let usage = event[ModelField.usage.rawValue] as? [String: Any] {
                result.append(
                    .usage(
                        input: usage[ModelField.inputTokens.rawValue] as? Int ?? 0,
                        output: usage[ModelField.outputTokens.rawValue] as? Int ?? 0))
            }
        }
        return result
    }
    private struct ProviderErrorPayload {
        let root: [String: Any]
        let response: [String: Any]?
        let error: [String: Any]?
        init(_ root: [String: Any]) {
            self.root = root
            response = root[ModelField.response.rawValue] as? [String: Any]
            error =
                (root[ModelField.error.rawValue] as? [String: Any])
                ?? (response?[ModelField.error.rawValue] as? [String: Any])
        }
    }
    private static func cleanDiagnostic(_ value: Any?, apiKey: String) -> String? {
        guard let text = value as? String else { return nil }
        let redacted =
            apiKey.isEmpty ? text : text.replacingOccurrences(of: apiKey, with: ModelHTTP.redacted)
        return String(
            redacted.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(1024))
    }
    private static func providerFailure(
        _ event: [String: Any], apiKey: String, status: Int? = nil, requestID: String? = nil
    ) -> ModelRequestFailure {
        let payload = ProviderErrorPayload(event)
        return ModelRequestFailure(
            message: providerMessage(payload, apiKey: apiKey)
                ?? ModelRequestDiagnostic.checkConnection,
            code: cleanDiagnostic(
                payload.error?[ModelField.code.rawValue] ?? event[ModelField.code.rawValue],
                apiKey: apiKey),
            parameter: cleanDiagnostic(
                payload.error?[ModelField.param.rawValue] ?? event[ModelField.param.rawValue],
                apiKey: apiKey),
            httpStatus: status,
            requestID: cleanDiagnostic(
                requestID ?? event[ModelField.requestId.rawValue] as? String, apiKey: apiKey))
    }
    private static func providerMessage(_ root: [String: Any], apiKey: String) -> String? {
        providerMessage(ProviderErrorPayload(root), apiKey: apiKey)
    }
    private static func providerMessage(_ payload: ProviderErrorPayload, apiKey: String) -> String?
    {
        let root = payload.root, error = payload.error
        let incomplete = payload.response?[ModelField.incompleteDetails.rawValue] as? [String: Any]
        let candidates = [
            error?[ModelField.message.rawValue], error?[ModelField.detail.rawValue],
            root[ModelField.error.rawValue] as? String,
            root[ModelField.message.rawValue], root[ModelField.detail.rawValue],
            error?[ModelField.code.rawValue], incomplete?[ModelField.reason.rawValue],
        ]
        for candidate in candidates {
            if let message = cleanDiagnostic(candidate, apiKey: apiKey), !message.isEmpty {
                return message
            }
        }
        return nil
    }
    private static func succeeded(_ response: URLResponse) -> Bool {
        guard let response = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(response.statusCode)
    }
    private func check(_ response: URLResponse, body: Data) throws {
        guard Self.succeeded(response) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                Self.providerMessage(root, apiKey: endpoint.apiKey) != nil
            {
                throw Self.providerFailure(
                    root, apiKey: endpoint.apiKey, status: status,
                    requestID: (response as? HTTPURLResponse)?.value(
                        forHTTPHeaderField: ModelHTTP.requestID))
            }
            throw WorkspaceError.invalid(
                ModelRequestDiagnostic.proxyFailure(status))
        }
    }
}
