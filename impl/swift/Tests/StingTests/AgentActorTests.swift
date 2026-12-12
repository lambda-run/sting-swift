import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import StingProtocol
import StingProviders
import StingRuntime

private final class MCPFixtureTransport: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        do {
            guard let stream = request.httpBody.map(InputStream.init(data:)) ?? request.httpBodyStream else {
                throw WorkspaceError.invalid("Missing MCP request body.")
            }
            stream.open()
            defer { stream.close() }
            let object = try JSONSerialization.jsonObject(with: stream)
            let body = try JSONDecoder().decode([String: ActionValue].self, from: JSONSerialization.data(withJSONObject: object))
            let method = body["method"]?.string
            let handshake = method == "initialize"
            guard handshake || (request.value(forHTTPHeaderField: "Mcp-Session-Id") == "fixture-session"
                && request.value(forHTTPHeaderField: "MCP-Protocol-Version") == "2025-06-18") else {
                throw WorkspaceError.invalid("Missing negotiated session headers.")
            }
            var result: ActionValue = .object([:])
            var status = 200
            let sse = method == "tools/call"
            switch method {
            case "initialize":
                result = .object(["protocolVersion": .string("2025-06-18"), "capabilities": .object(["tools": .object([:])])])
            case "notifications/initialized": status = 202
            case "tools/list":
                if case .object(let params) = body["params"], params["cursor"] == nil {
                    result = .object(["tools": .array([]), "nextCursor": .string("second")])
                } else {
                    result = .object(["tools": .array([.object(["name": .string("lookup"),
                        "inputSchema": .object(["type": .string("object"), "required": .array([.string("query")]),
                            "properties": .object(["query": .object(["type": .string("object")])])])])])])
                }
            case "tools/call":
                guard case .object(let params) = body["params"], params["name"] == .string("lookup"),
                      case .object(let args) = params["arguments"], case .object(let query) = args["query"],
                      query["topic"] == .string("actor") else { throw WorkspaceError.invalid("Wrong MCP arguments.") }
                result = .object(["content": .array([.object(["type": .string("text"), "text": .string("Server evidence")])])])
            default: throw WorkspaceError.invalid("Unexpected MCP method")
            }
            let headers = ["Mcp-Session-Id": "fixture-session", "Content-Type": sse ? "text/event-stream" : "application/json"]
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let id = body["id"] {
                let data = try JSONEncoder().encode(["jsonrpc": .string("2.0"), "id": id, "result": result])
                let payload = sse ? Data(("event: message\ndata: " + String(decoding: data, as: UTF8.self) + "\n\n").utf8) : data
                client?.urlProtocol(self, didLoad: payload)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

private struct RegisteredToolsModel: ModelProvider {
    var supportsTools: Bool { true }
    func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> { stream(ModelRequest(messages: messages)) }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { output in
            defer { output.finish() }
            if let turn = request.messages.last, turn.role == .tool {
                let success = turn.toolResults.count == 2 && turn.toolResults.allSatisfy { !$0.isError }
                output.yield(.text(success ? "Both tools replied" : "Tool failed"))
            } else {
                guard ["fixture_echo", "mcp__test__lookup"].allSatisfy({ name in request.tools.contains { $0.name == name } }) else {
                    output.finish(throwing: WorkspaceError.invalid("Registered tools missing from model request"))
                    return
                }
                output.yield(.toolCall(ActionCall(id: "one", name: "fixture_echo", arguments: [:])))
                output.yield(.toolCall(ActionCall(id: "two", name: "mcp__test__lookup", arguments: ["query": .object(["topic": .string("actor")])])))
            }
        }
    }
}

struct AgentActorTests {
    @Test func nestedChatOwnsItsActorAndItsToolRegistrations() async throws {
        let engine = try WorkspaceEngine()
        let parent = try #require(await engine.send(.create(parentID: nil, title: "Agent", content: .agent(provider: "fixture"))))
        let child = try #require(await engine.send(.create(parentID: parent, title: "Chat", content: .conversation)))
        let message = try #require(await engine.send(.create(parentID: child, title: "Question", content: .message(role: .user, body: "Hello"))))
        let parentActor = try await engine.agent(for: parent)
        let childActor = try await engine.agent(for: child)
        let messageActor = try await engine.agent(for: message)
        #expect(parentActor !== childActor)
        #expect(childActor === messageActor)
        let tool = AgentTool(.init(name: "fixture_tool", description: "Read fixture", effect: .read, fields: [:])) { _, _ in .string("ok") }
        try await parentActor.register(tool)
        try await childActor.register(tool)
        await engine.shutdown()
    }

    @Test func registeredToolAndPagedMCPServerRunThroughTheSameChatActor() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MCPFixtureTransport.self]
        let server = try MCPToolServer(.init(id: "test", url: URL(string: "https://fixture.invalid/mcp")!), configuration: configuration)
        let engine = try WorkspaceEngine()
        try await engine.registerMCPServer(server)
        await engine.configureModel(id: "fixture", provider: RegisteredToolsModel())
        let chat = try #require(await engine.send(.create(parentID: nil, title: "Actor chat", content: .conversation)))
        let agent = try await engine.agent(for: chat)
        try await agent.register(AgentTool(.init(name: "fixture_echo", description: "Echo", effect: .read, fields: [:])) { _, _ in .string("Echo") })
        for _ in 0..<2 {
            let run = try #require(await engine.send(.send(parentID: chat, text: "Check", providerID: "fixture", approvalMode: .yolo)))
            for _ in 0..<400 {
                if await engine.snapshot().node(run)?.status != .running { break }
                try await Task.sleep(for: .milliseconds(5))
            }
            let snapshot = await engine.snapshot()
            #expect(snapshot.node(run)?.content.text == "Both tools replied", Comment(rawValue: snapshot.node(run)?.output ?? ""))
            let actions = snapshot.children(of: run).compactMap(\.actionResult)
            #expect(actions.count == 2)
            #expect(actions.contains { $0.content.string == "Echo" })
            #expect(actions.contains { result in
                guard case .object(let fields) = result.content else { return false }
                return fields["content"] == .array([.object(["type": .string("text"), "text": .string("Server evidence")])])
            })
            let same = try await engine.agent(for: run)
            #expect(agent === same)
            #expect(await agent.runs.isEmpty)
        }
        await engine.shutdown()
    }
}
