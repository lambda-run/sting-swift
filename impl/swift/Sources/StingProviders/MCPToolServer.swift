import Foundation
import StingProtocol
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private enum MCPDiagnostic {
    static let invalidEndpoint = "Invalid MCP server ID or endpoint."
    static let toolsUnavailable = "MCP server did not negotiate tool support."
    static let invalidToolList = "Invalid MCP tool list."
    static let invalidToolDefinition = "Invalid MCP tool definition."
    static let invalidCursor = "Invalid MCP pagination cursor."
    static let missingToolResult = "Missing MCP tool result."
    static let toolFailed = "MCP tool failed."
    static let invalidEnvelope = "Invalid MCP envelope."
    static let requestFailed = "MCP request failed."
    static let missingResult = "Missing MCP result."
    static let invalidHTTPResponse = "Invalid MCP HTTP response."
    static let responseTooLarge = "MCP response exceeds 1 MiB."
    static let missingMatchingResult = "MCP response ended without the matching result."
    static func invalidToolName(_ name: String) -> String {
        "Duplicate or unsupported MCP tool name: \(name)"
    }
    static func httpStatus(_ code: Int) -> String {
        "MCP HTTP \(code)"
    }
}

/// MCP Streamable HTTP transport. A server connection is shared across agent runs.
public actor MCPToolServer {
    public struct Configuration: Codable, Sendable {
        public static let filename = "mcp-servers.json"
        public let id: String
        public let url: URL
        public init(id: String, url: URL) { self.id = id; self.url = url }
    }
    public struct Tool: Sendable {
        public let name: String
        public let spec: ActionSpec
    }
    private enum Method: String, Encodable {
        case initialize, initialized = "notifications/initialized", list = "tools/list", call = "tools/call"
    }
    private struct RPCRequest: Encodable {
        let jsonrpc = rpcVersion
        let id: String?
        let method: Method
        let params: [String: ActionValue]
    }

    private struct RPCResponse: Decodable {
        let jsonrpc: String
        let id: ActionValue?
        let result: ActionValue?
        let error: ActionValue?
    }

    private static let acceptHeader = "Accept"
    private static let objectSchemaType = "object"
    private static let toolPrefix = "mcp__"
    private static let toolSeparator = "__"
    private static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "[::1]", "::1"]
    private static let rpcVersion = "2.0"
    private static let version = "2025-06-18"
    private static let sessionHeader = "Mcp-Session-Id"
    private static let versionHeader = "MCP-Protocol-Version"
    private static let eventStreamMediaType = "text/event-stream"
    private enum Field: String {
        case protocolVersion, capabilities, clientInfo, version, cursor, nextCursor, isError
    }
    private static let clientInfo = ActionValue.object([ModelField.name.rawValue: .string("Sting"), Field.version.rawValue: .string("1")])
    public nonisolated let id: String
    private let url: URL
    private let configuration: URLSessionConfiguration
    private var discovery: Task<[Tool], Error>?
    private var sessionID: String?
    public init(_ server: Configuration, configuration: URLSessionConfiguration = .ephemeral) throws {
        let host = server.url.host?.lowercased() ?? ""
        let loopback = Self.loopbackHosts.contains(host)
        guard !host.isEmpty, server.url.user == nil, server.url.password == nil,
              server.url.scheme == "https" || (loopback && server.url.scheme == "http"),
              !server.id.isEmpty, server.id.count <= 24,
              server.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
        else { throw WorkspaceError.invalid(MCPDiagnostic.invalidEndpoint) }
        id = server.id
        url = server.url
        self.configuration = configuration
    }
    public func tools() async throws -> [Tool] {
        if let discovery { return try await discovery.value }
        let task = Task { try await discover() }
        discovery = task
        do { return try await task.value }
        catch { discovery = nil; sessionID = nil; throw error }
    }
    private func discover() async throws -> [Tool] {
        let hello = try await request(.initialize, parameters: [
            Field.protocolVersion.rawValue: .string(Self.version), Field.capabilities.rawValue: .object([:]),
            Field.clientInfo.rawValue: Self.clientInfo])
        guard hello[Field.protocolVersion.rawValue] == .string(Self.version),
              case .object(let capabilities) = hello[Field.capabilities.rawValue], capabilities[ModelField.tools.rawValue] != nil
        else { throw WorkspaceError.invalid(MCPDiagnostic.toolsUnavailable) }
        _ = try await request(.initialized, parameters: [:])
        var tools: [Tool] = [], cursors = Set<String>(), names = Set<String>(), cursor: String?
        repeat {
            let result = try await request(.list, parameters: cursor.map { [Field.cursor.rawValue: .string($0)] } ?? [:])
            guard case .array(let entries) = result[ModelField.tools.rawValue] else { throw WorkspaceError.invalid(MCPDiagnostic.invalidToolList) }
            for entry in entries {
                guard case .object(let fields) = entry, let remote = fields[ModelField.name.rawValue]?.string,
                      case .object(let schema) = fields[ModelField.mcpInputSchema.rawValue], schema[ModelField.type.rawValue] == .string(Self.objectSchemaType)
                else { throw WorkspaceError.invalid(MCPDiagnostic.invalidToolDefinition) }
                let name = Self.toolPrefix + id + Self.toolSeparator + remote.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "_" }.joined()
                guard name.count <= 64, !remote.isEmpty, names.insert(name).inserted, tools.count < 256
                else { throw WorkspaceError.invalid(MCPDiagnostic.invalidToolName(remote)) }
                let spec = ActionSpec(name: name, description: fields[ModelField.description.rawValue]?.string ?? remote,
                                      effect: .network, fields: [:], serverSchema: .object(schema))
                tools.append(Tool(name: remote, spec: spec))
            }
            cursor = result[Field.nextCursor.rawValue]?.string
            if let cursor, !cursors.insert(cursor).inserted || cursors.count > 256 {
                throw WorkspaceError.invalid(MCPDiagnostic.invalidCursor)
            }
        } while cursor != nil
        return tools
    }
    public func call(_ tool: Tool, arguments: [String: ActionValue]) async throws -> ActionValue {
        let result = try await request(.call, parameters: [ModelField.name.rawValue: .string(tool.name), ModelField.arguments.rawValue: .object(arguments)])
        guard case .array(let content) = result[ModelField.content.rawValue] else { throw WorkspaceError.invalid(MCPDiagnostic.missingToolResult) }
        if result[Field.isError.rawValue] == .bool(true) {
            let detail = content.compactMap { part -> String? in
                guard case .object(let block) = part else { return nil }
                return block[ModelField.text.rawValue]?.string
            }.joined(separator: "\n")
            throw WorkspaceError.invalid(detail.isEmpty ? MCPDiagnostic.toolFailed : String(detail.prefix(8192)))
        }
        return .object(result)
    }
    private func request(_ method: Method, parameters: [String: ActionValue]) async throws -> [String: ActionValue] {
        let requestID = method == .initialized ? nil : UUID().uuidString
        let payload = RPCRequest(id: requestID, method: method, params: parameters)
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = ModelHTTP.post
        request.setValue(ModelHTTP.json, forHTTPHeaderField: ModelHTTP.contentType)
        request.setValue([ModelHTTP.json, Self.eventStreamMediaType].joined(separator: ", "), forHTTPHeaderField: Self.acceptHeader)
        if method != .initialize {
            request.setValue(Self.version, forHTTPHeaderField: Self.versionHeader)
            if let sessionID { request.setValue(sessionID, forHTTPHeaderField: Self.sessionHeader) }
        }
        request.httpBody = try JSONEncoder().encode(payload)
        let transport = ModelHTTPStream(request: request, configuration: configuration)
        defer { transport.cancel() }
        var body = Data(), lines = SSELineBuffer(), fragments: [String] = [], sse = false, accepted = false
        func decode(_ data: Data) throws -> [String: ActionValue]? {
            let envelope = try JSONDecoder().decode(RPCResponse.self, from: data)
            guard envelope.jsonrpc == Self.rpcVersion else { throw WorkspaceError.invalid(MCPDiagnostic.invalidEnvelope) }
            guard let requestID, envelope.id == .string(requestID) else { return nil }
            if case .object(let error) = envelope.error { throw WorkspaceError.invalid(error[ModelField.message.rawValue]?.string ?? MCPDiagnostic.requestFailed) }
            guard case .object(let result) = envelope.result else { throw WorkspaceError.invalid(MCPDiagnostic.missingResult) }
            return result
        }
        for try await event in transport.events {
            try Task.checkCancellation()
            switch event {
            case .response(let response):
                guard let http = response as? HTTPURLResponse else { throw WorkspaceError.invalid(MCPDiagnostic.invalidHTTPResponse) }
                if http.statusCode == 404, sessionID != nil {
                    discovery = nil
                    sessionID = nil
                }
                guard (200..<300).contains(http.statusCode) else { throw WorkspaceError.invalid(MCPDiagnostic.httpStatus(http.statusCode)) }
                if method == .initialize { sessionID = http.value(forHTTPHeaderField: Self.sessionHeader) }
                accepted = true
                sse = http.mimeType == Self.eventStreamMediaType
            case .data(let bytes):
                if sse {
                    for line in try lines.append(bytes) {
                        if line.hasPrefix(ModelHTTP.eventDataPrefix) {
                            let value = line.dropFirst(ModelHTTP.eventDataPrefix.count)
                            fragments.append(String(value.first == " " ? value.dropFirst() : value))
                        } else if line.isEmpty, !fragments.isEmpty {
                            let data = Data(fragments.joined(separator: "\n").utf8)
                            fragments.removeAll()
                            if let result = try decode(data) { return result }
                        }
                    }
                } else {
                    guard body.count + bytes.count <= 1_048_576 else { throw WorkspaceError.invalid(MCPDiagnostic.responseTooLarge) }
                    body.append(bytes)
                }
            }
        }
        if requestID == nil, accepted { return [:] }
        if !sse, let result = try decode(body) { return result }
        throw WorkspaceError.invalid(MCPDiagnostic.missingMatchingResult)
    }
}
