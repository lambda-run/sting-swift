import Foundation
import Testing
import StingProviders
import StingProtocol
import StingRuntime
import StingRender

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.url?.path == "/api/chat" {
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "text/plain"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let stream = request.httpBody.map(InputStream.init(data:)) ?? request.httpBodyStream
            stream?.open()
            defer { stream?.close() }
            let payload = stream.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let messages = payload?["messages"] as? [[String: String]] ?? []
            let options = payload?["chatOptions"] as? [String: Any]
            let system = options?["systemPrompt"] as? String ?? ""
            // Tool instructions belong in the system field, never in the greeting.
            let last = messages.last?["content"] ?? ""
            if let greeting = last.components(separatedBy: "\n").first,
                ["hi what is up", "What did you say?"].contains(greeting),
                (last != greeting || messages.contains { $0["content"] == "Understood." }) {
                client?.urlProtocol(self, didLoad: Data(#"<|stats|>{"decode_tokens":0}<|/stats|>"#.utf8))
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            var reply = "Hi ✓"
            if last.hasPrefix("Fresh chat") {
                reply = messages == [["role": "user", "content": "Fresh chat"]] ? "Fresh ✓" : "Inherited context"
            }
            if messages.last?["content"] == "What did you say?" {
                let history = messages.suffix(3)
                let roles = history.compactMap { $0["role"] }
                let contents = history.compactMap { $0["content"] }
                let remembered = roles == ["user", "assistant", "user"]
                    && contents == ["hi what is up", "Hi ✓", "What did you say?"]
                reply = remembered ? "I said Hi ✓" : "History missing"
            }
            if system.contains("Tools: ") {
                func json(_ value: [String: Any]) -> String {
                    String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
                }
                func answer(_ text: String) -> String { json(["role": "assistant", "content": text]) }
                func call(_ id: String, _ name: String, _ args: [String: Any]) -> String {
                    json(["role": "assistant", "tool_calls": [["id": id, "type": "function",
                        "function": ["name": name, "arguments": json(args)]]]])
                }
                let quote = "https://query1.finance.yahoo.com/v8/finance/chart/NVDA?interval=1d&range=1d"
                if let tool = try? JSONSerialization.jsonObject(with: Data(last.utf8)) as? [String: Any],
                    tool["role"] as? String == "tool", let id = tool["tool_call_id"] as? String,
                    let value = tool["content"] as? String,
                    let result = try? JSONDecoder().decode(ActionResult.self, from: Data(value.utf8)), result.callID == id {
                    var fields: [String: ActionValue] = [:]
                    if case .object(let values) = result.content { fields = values }
                    if result.isError { reply = answer(result.content.string ?? "Tool failed") }
                    else if id == "read-file" { reply = answer(fields["content"]?.string ?? "Missing contents") }
                    else if id == "chat-tool" { reply = answer(result.content.string ?? "Missing result") }
                    else if id == "search" {
                        reply = fields["body"]?.string?.contains("NVDA") == true
                            ? call("chart", "web_fetch", ["url": quote]) : answer("Missing search result")
                    } else if let output = fields["output"]?.string {
                        let status = fields["exitCode"]
                        reply = answer((status == .number(7) ? "Command exited with status 7.\n" : "") + output.trimmingCharacters(in: .newlines))
                    } else {
                        reply = answer(fields["body"]?.string?.contains("123.45") == true ? "Fixture quote: USD 123.45" : "Missing quote")
                    }
                } else if last.hasPrefix("hi hi what is this file"), let header = last.components(separatedBy: "\n")
                    .first(where: { $0.hasPrefix("Resource: fixture.swift [") }), let start = header.firstIndex(of: "[") {
                    let id = String(header[header.index(after: start)...].dropLast())
                    reply = json(["role": "assistant", "tool_calls": [["id": "read-file", "type": "function",
                        "function": ["name": "resource_read", "parameters": ["resourceID": id]]]]])
                } else {
                    switch last {
                    case "Get Nvidia's current share price from Yahoo":
                        reply = call("search", "web_fetch", ["url": "https://query1.finance.yahoo.com/v1/finance/search?q=Nvidia&quotesCount=8&newsCount=0"])
                    case "Run the registered chat tool": reply = call("chat-tool", "fixture_lookup", [:])
                    case "Fetch the fixture URL":
                        reply = call("fetch", "web_fetch", ["url": "https://quote.fixture.invalid/chart/NVDA"])
                    case "curl yahoo nvidia", "Can you use curl?":
                        reply = call("curl", "command_run", ["command": "curl -fsSL '" + quote + "'"])
                    case "Which directory is this chat working in?", "Which directory is this project in?":
                        reply = call("pwd", "command_run", ["command": "pwd"])
                    case "Show me the command to print my directory": reply = answer("```bash\npwd\n```")
                    case "Use Bash to calculate six times seven":
                        reply = call("multiply", "command_run", ["command": "printf '%d' $((6 * 7))"])
                    case "Use Bash to print two lines": reply = call("lines", "command_run", ["command": "printf 'one\\ntwo\\n'"])
                    case "Use Bash to print hello": reply = call("hello", "command_run", ["command": "printf hello"])
                    case "Run a command that exits with seven": reply = call("fail", "command_run", ["command": "printf failed; exit 7"])
                    case "Run the invalid batch":
                        let batch: [[String: Any]] = [
                            ["id": "one", "type": "function", "function": ["name": "command_run", "arguments": json(["command": "printf first"])]],
                            ["id": "two", "type": "function", "function": ["name": "missing_function", "arguments": "{}"]]
                        ]
                        reply = json(["role": "assistant", "tool_calls": batch])
                    case "Use Bash to print a number", "Try using bash.": reply = "Here is the script fixture-secret:\n~~~\n<svg/>\n~~~"
                    case "Get a Yahoo stock price with no ticker": reply = #"{"jsonrpc":"2.0","id":1,"result":{"status":200}}"#
                    case "Plain reply please": reply = "A plain answer."
                    case "Repair the call":
                        reply = system.contains("previous response was rejected") ? call("repaired", "command_run", ["command": "printf repaired"]) : "{invalid"
                    default: reply = answer(reply)
                    }
                }
            }
            if ["what are the tools you have?", "what tool calls do you have?"].contains(last) {
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            let body = reply + #"<|stats|>{"prefill_tokens":12,"decode_tokens":3,"decode_rate":17000}<|/stats|>"#
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if request.url?.host == "query1.finance.yahoo.com" {
            let search = request.url?.path == "/v1/finance/search"
                && request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first(where: { $0.name == "q" })?.value == "Nvidia"
            let correct = (search || request.url?.absoluteString == "https://query1.finance.yahoo.com/v8/finance/chart/NVDA?interval=1d&range=1d")
                && request.httpMethod == "GET" && request.value(forHTTPHeaderField: "User-Agent") == "Mozilla/5.0"
            let response = HTTPURLResponse(url: request.url!, statusCode: correct ? 200 : 404,
                httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let data = search ? #"{"quotes":[{"symbol":"NVDL","shortname":"2x Long NVDA","quoteType":"ETF"},{"symbol":"NVDA","longname":"NVIDIA Corporation","quoteType":"EQUITY"}]}"#
                : #"{"chart":{"result":[{"meta":{"symbol":"NVDA","currency":"USD","regularMarketPrice":123.45,"regularMarketTime":1795802400}}]}}"#
            client?.urlProtocol(self, didLoad: Data(data.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if request.url?.host == "quote.fixture.invalid" {
            let success = request.url?.path == "/chart/NVDA" && request.httpMethod == "GET"
            let response = HTTPURLResponse(url: request.url!, statusCode: success ? 200 : 404,
                httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"regularMarketPrice":123.45,"currency":"USD","regularMarketTime":1795802400}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let anthropic = request.url!.path.hasSuffix("/messages")
        let responses = request.url!.path.hasSuffix("/responses")
        let body =
            responses
            ? """
            data: {"type":"response.output_text.delta","delta":"Hello ChatGPT ✓"}

            data: {"type":"response.completed","response":{"usage":{"input_tokens":5,"output_tokens":3}}}

            """
            : anthropic
                ? """
                data: {"type":"message_start","message":{"usage":{"input_tokens":5,"output_tokens":0}}}

                data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello Claude ✓"}}

                data: {"type":"message_delta","usage":{"output_tokens":3}}

                data: {"type":"message_stop"}

                """
                : """
                data: {"choices":[{"delta":{"content":"Hello ChatGPT ✓"}}]}

                data: {"choices":[],"usage":{"prompt_tokens":5,"completion_tokens":3}}

                data: [DONE]

                """
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct ProxyTests {
    @Test func localModelRequestsFetchAndReceivesItsActualResult() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = ProxyModelProvider(endpoint: .init(baseURL: "https://fixture.invalid/api",
            model: "fixture", style: .chatJimmy), session: session)
        let registry = ActionRegistry { spec, _, _ in spec.effect == .network }
        try await WebFetch.register(in: registry, configuration: config)
        let context = ActionContext(workspaceID: "test", origin: .model)
        let agent = Agent(id: context.workspaceID)
        actor Log {
            var calls: [String] = [], reply = ""
            func record(_ event: AgentEvent) {
                switch event {
                case .actionStarted(let call): calls.append(call.name)
                case .model(.text(let text)): reply += text
                default: break
                }
            }
        }
        let named = Log()
        try await agent.run(messages: [.init(role: .user, content: "Get Nvidia's current share price from Yahoo")],
            model: provider, registry: registry, context: context) { await named.record($0) }
        #expect(await named.calls == [BuiltinAction.webFetch.rawValue, BuiltinAction.webFetch.rawValue])
        #expect(await named.reply == "Fixture quote: USD 123.45")
        let log = Log()
        try await agent.run(messages: [.init(role: .user, content: "Fetch the fixture URL")],
            model: provider, registry: registry, context: context) { await log.record($0) }
        #expect(await log.calls == [BuiltinAction.webFetch.rawValue])
        #expect(await log.reply == "Fixture quote: USD 123.45")

        let denied = ActionRegistry()
        try await WebFetch.register(in: denied, configuration: config)
        let call = ActionCall(id: "denied", name: BuiltinAction.webFetch.rawValue,
            arguments: ["url": .string("https://quote.fixture.invalid/chart/NVDA")])
        #expect(await denied.invoke(call, context: context).failure == .denied)
        let missing = await registry.invoke(.init(id: "missing", name: call.name,
            arguments: ["url": .string("https://quote.fixture.invalid/missing")]), context: context)
        #expect(missing.isError && missing.content.string?.contains("HTTP 404") == true)
    }
    @Test(arguments: ["Try using bash.", "Get a Yahoo stock price with no ticker"])
    func rejectedLocalModelReplySurvivesReloadAndCanBeCopied(prompt: String) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let model = ProxyModelProvider(endpoint: .init(baseURL: "https://fixture.invalid/api",
            model: "fixture", style: .chatJimmy, apiKey: "fixture-secret"), session: session)
        let engine = try WorkspaceEngine()
        let root = try #require(await engine.snapshot().primaryWorkspace)
        await engine.configureModel(id: LocalModel.route, provider: model)
        let id = try #require(await engine.send(.send(parentID: root.id, text: prompt, providerID: LocalModel.route)))
        for _ in 0..<100 {
            if await engine.snapshot().node(id)?.status == .failed { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let data = try WireCodec.encoder().encode(await engine.snapshot())
        let restored = try WireCodec.decoder().decode(WorkspaceSnapshot.self, from: data)
        let failed = try #require(restored.node(id))
        let received = try #require(failed.modelFailure?.rejectedToolReply)
        let chat = try #require(restored.nodes.first { $0.content == .conversation && restored.ancestors(of: id).contains($0) })
        let document = ConversationDocument.make(root: chat, snapshot: restored)
        let run = try #require(document.meta?.runs[id])
        #expect(run.agentRounds?.first?.userPrompt == prompt)
        #expect(run.agentRounds?.first?.instructions.first?.role == .system)
        #expect(run.localModelRequests?.first?.lastInput == prompt)
        #expect(document.meta?.messageQueue.contains { $0.resultID == id } == true)
        let recorded = try #require(failed.localModelPrompts?.first)
        #expect(recorded.toolInstruction == nil)
        #expect(recorded.systemPrompt.contains("tool_calls"))
        #expect(MessageRunSummary(failed).text.contains(recorded.systemPrompt))
        #expect(failed.status == .failed)
        #expect(restored.children(of: id).allSatisfy { $0.actionCall == nil })
        if prompt == "Try using bash." {
            #expect(received == "Here is the script [redacted]:\n~~~\n<svg/>\n~~~")
            #expect(failed.output.contains("Expected an assistant message"))
        } else {
            #expect(received == #"{"jsonrpc":"2.0","id":1,"result":{"status":200}}"#)
            #expect(failed.output.contains("No function ran"))
        }
        var frame = DisplayList(width: 720, height: 900)
        Notebook(root: root, snapshot: restored).draw(snapshot: restored,
            in: Rect(0, 0, 720, 900), scroll: 0, into: &frame)
        #expect(frame.hits.contains { $0.action == .copyText && $0.value.trimmingCharacters(in: .newlines) == received })
        await engine.shutdown()
    }

    @Test func ordinaryLocalModelProseNeedsOneHTTPRequest() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let model = ProxyModelProvider(endpoint: .init(baseURL: "https://fixture.invalid/api",
            model: "fixture", style: .chatJimmy), session: session)
        let spec = ActionSpec(name: BuiltinAction.webFetch.rawValue, description: "Fetch", effect: .network, fields: ["url": .string])
        var attempts = 0, answer = ""
        for try await event in model.stream(ModelRequest(messages: [.init(role: .user, content: "Plain reply please")], tools: [spec])) {
            if case .localModelPrompt = event { attempts += 1 }
            if case .text(let part) = event { answer += part }
        }
        #expect(attempts == 1)
        #expect(answer == "A plain answer.")
    }
    @Test func localModelRunsBashAndReportsActualOutput() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let model = ProxyModelProvider(endpoint: .init(baseURL: "https://fixture.invalid/api",
            model: "fixture", style: .chatJimmy), session: session)
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let context = ActionContext(workspaceID: workspace, origin: .model)
        let agent = Agent(id: context.workspaceID)
        let registry = try await engine.actionRegistry { spec, _, _ in spec.effect == .process }
        actor Reply {
            var text = "", calls: [ActionCall] = []
            func record(_ event: AgentEvent) {
                if case .model(.text(let part)) = event { text += part }
                if case .actionStarted(let call) = event { calls.append(call) }
            }
        }
        for (prompt, expected) in [("Use Bash to calculate six times seven", "42"),
            ("Use Bash to print hello", "hello"), ("Repair the call", "repaired"),
            ("Use Bash to print two lines", "one\ntwo"),
            ("Run a command that exits with seven", "Command exited with status 7.\nfailed")] {
            let reply = Reply()
            try await agent.run(messages: [.init(role: .user, content: prompt)], model: model,
                registry: registry, context: context, shellDirectory: FileManager.default.temporaryDirectory.path) {
                    await reply.record($0)
                }
            #expect(await reply.calls.map(\.name) == [BuiltinAction.commandRun.rawValue])
            #expect(await reply.text == expected)
        }
        for question in ["Which directory is this chat working in?", "Which directory is this project in?"] {
            let implicit = Reply()
            try await agent.run(messages: [.init(role: .user, content: question)],
                model: model, registry: registry, context: context, shellDirectory: "/tmp") { await implicit.record($0) }
            #expect(await implicit.calls.map(\.name) == [BuiltinAction.commandRun.rawValue])
            #expect(["/tmp", "/private/tmp"].contains(await implicit.text))
        }
        let example = Reply()
        try await agent.run(messages: [.init(role: .user, content: "Show me the command to print my directory")],
            model: model, registry: registry, context: context, shellDirectory: "/tmp") { await example.record($0) }
        #expect(await example.calls.isEmpty)
        #expect(await example.text.contains("pwd"))
        let ambiguous = Reply()
        await #expect(throws: ModelRequestFailure.self) {
            try await agent.run(messages: [.init(role: .user, content: "Use Bash to print a number")],
                model: model, registry: registry, context: context, shellDirectory: "/tmp") { await ambiguous.record($0) }
        }
        #expect(await ambiguous.calls.isEmpty)
        await #expect(throws: ModelRequestFailure.self) {
            try await agent.run(messages: [.init(role: .user, content: "Run the invalid batch")],
                model: model, registry: registry, context: context, shellDirectory: "/tmp") { await ambiguous.record($0) }
        }
        #expect(await ambiguous.calls.isEmpty)
        let denied = try await engine.actionRegistry()
        let quote = Reply()
        try await agent.run(messages: [.init(role: .user, content: "Get Nvidia's share price from Yahoo"),
            .init(role: .assistant, toolCalls: [.init(id: "previous", name: BuiltinAction.webFetch.rawValue,
                arguments: ["url": .string("https://query1.finance.yahoo.com/v8/finance/chart/NVDA?interval=1d&range=1d")])]),
            .init(role: .user, content: "Try it again."), .init(role: .assistant, content: "HTTP 404 for NVDA.O"),
            .init(role: .user, content: "Can you use curl?")],
            model: model, registry: denied, context: context) { await quote.record($0) }
        let call = try #require(await quote.calls.first)
        #expect(call.name == BuiltinAction.commandRun.rawValue)
        #expect(call.arguments["command"]?.string?.contains("/v8/finance/chart/NVDA?interval=1d&range=1d") == true)
        #expect(await quote.text.contains("User declined"))
        await registry.shutdown()
        await denied.shutdown()
        await engine.configureModel(id: LocalModel.route, provider: model)
        let chatID = try #require(await engine.send(.create(parentID: workspace, title: "Shell test", content: .conversation)))
        let replyID = try #require(await engine.send(.send(parentID: chatID, text: "Use Bash to calculate six times seven",
            providerID: LocalModel.route, approvalMode: .yolo)))
        for _ in 0..<200 {
            if await engine.snapshot().node(replyID)?.status != .running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let snapshot = await engine.snapshot(), chat = try #require(snapshot.node(chatID))
        var document = ConversationDocument.make(root: chat, snapshot: snapshot)
        let run = try #require(document.meta?.runs[replyID]), action = try #require(run.toolExecutions?.first)
        #expect(action.result?.callID == action.call.id)
        #expect(run.agentRounds?.last?.toolResultIDs == [action.call.id])
        #expect(run.localModelRequests?.count == 2)
        let source = EditableDocument(resourceID: chatID, originalText: String(decoding: try document.jsonData(), as: UTF8.self),
            path: nil, conversationJSON: true)
        let turn = try #require(document.messages.firstIndex { $0.id == replyID })
        document.messages[turn].content[0].text = "Forty-two"
        _ = try await engine.saveDocument(source, text: String(decoding: try document.jsonData(), as: UTF8.self))
        let updated = await engine.snapshot()
        #expect(updated.node(replyID)?.content.text == "Forty-two")
        #expect(ConversationDocument.make(root: chat, snapshot: updated).meta?.runs[replyID] == run)
        await engine.shutdown()
    }

    @Test func localConnectionUsesConversationAgentCatalogAndFollowsUp() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let engine = try WorkspaceEngine()
        await engine.configureModel(id: LocalModel.route, provider: ProxyModelProvider(
            endpoint: .init(baseURL: "https://fixture.invalid/api", model: "fixture", style: .chatJimmy), session: session))
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let chat = try #require(await engine.send(.create(parentID: workspace, title: "Registry fixture", content: .conversation)))
        let agent = try await engine.agent(for: chat)
        let tool = ActionSpec(name: "fixture_lookup", description: "Read fixture value", effect: .read, fields: [:])
        let value = UUID().uuidString
        try await agent.register(AgentTool(tool) { _, _ in .string(value) })
        let reply = try #require(await engine.send(.send(parentID: chat, text: "Run the registered chat tool",
            providerID: LocalModel.route, approvalMode: .ask)))
        for _ in 0..<300 {
            if await engine.snapshot().node(reply)?.status != .running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let node = try #require(await engine.snapshot().node(reply))
        #expect(node.content.text == value)
        let round = try #require(node.agentRoundPrompts?.first)
        let prompt = try #require(node.localModelPrompts?.first?.systemPrompt)
        let schema = try #require(prompt.components(separatedBy: "Tools: ").last)
        let tools = try #require(JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [[String: Any]])
        let names = tools.compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        #expect(names == round.availableTools)
        #expect(names.contains(tool.name))
        #expect(names.contains(BuiltinAction.resourceRead.rawValue))
        #expect(names.contains(BuiltinAction.agentDelegate.rawValue))
        #expect(round.instructions.allSatisfy { prompt.contains($0.content) })
        #expect(node.agentRoundPrompts?.last?.toolResultIDs == ["chat-tool"])

        let registry = try await engine.actionRegistry { _, _, _ in true }
        let nested = await registry.invoke(ActionCall(id: "consult", name: BuiltinAction.askLocalModel.rawValue,
            arguments: [ActionField.text.rawValue: .string("Run the registered chat tool")]),
            context: ActionContext(workspaceID: workspace, origin: .model, ownerID: chat))
        #expect(!nested.isError && nested.content.string == value)
        await registry.shutdown()
        await engine.shutdown()
    }

    @Test func fileInspectionAndToolInventoryUseTheChatRegistry() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let engine = try WorkspaceEngine()
        await engine.configureModel(id: LocalModel.route, provider: ProxyModelProvider(
            endpoint: .init(baseURL: "https://fixture.invalid/api", model: "fixture", style: .chatJimmy), session: session))
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let chat = try #require(await engine.send(.create(parentID: workspace, title: "Inspect", content: .conversation)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".swift")
        let contents = "let marker = \"" + UUID().uuidString + "\""
        try Data(contents.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try #require(await engine.send(.create(parentID: workspace, title: "fixture.swift", content: .artifact(path: url.path))))
        func ask(_ text: String, references: [String] = []) async throws -> ResourceNode {
            let id = try #require(await engine.send(.send(parentID: chat, text: text, providerID: LocalModel.route,
                contextIDs: references, approvalMode: .ask)))
            for _ in 0..<300 {
                if let node = await engine.snapshot().node(id), node.status != .running { return node }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw WorkspaceError.invalid("Chat fixture timed out")
        }
        let inspected = try await ask("hi hi what is this file", references: [file])
        #expect(inspected.content.text == contents)
        #expect(inspected.modelTurns?.first?.toolCalls.map(\.name) == [BuiltinAction.resourceRead.rawValue])
        #expect(inspected.localModelPrompts?.count == 2)
        let tools = try #require(inspected.agentRoundPrompts?.first?.availableTools)
        for text in ["what are the tools you have?", "what tool calls do you have?"] {
            let listed = try await ask(text)
            #expect(listed.status == .complete)
            let rows = listed.content.text.components(separatedBy: "\n").filter { $0.hasPrefix("- ") }
            #expect(rows.sorted() == tools.map { "- `\($0)`" }.sorted())
            #expect(listed.content.text.contains("**Shell**\n\n- `shell_input`\n- `shell_run`\n- `shell_start`"))
            #expect(listed.localModelPrompts?.isEmpty == true)
            #expect(listed.modelTurns?.count == 1)
            #expect(listed.modelTurns?.first?.toolCalls.isEmpty == true)
        }
        await engine.shutdown()
    }

    @Test func agentAsksNamedConnectionThroughNetworkAction() async throws {
        let engine = try WorkspaceEngine()
        let context = ActionContext(workspaceID: try #require(await engine.snapshot().primaryWorkspace?.id), origin: .model)
        let call = ActionCall(id: "consult", name: BuiltinAction.askLocalModel.rawValue,
                              arguments: ["text": .string("Fresh chat")])
        let allowed = try await engine.actionRegistry { spec, _, _ in spec.effect == .network }
        let unavailable = await allowed.invoke(call, context: context)
        #expect(unavailable.isError && unavailable.content.string?.contains("Connect LocalModel") == true)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let preset = ConnectionPreset.chatJimmy
        let endpoint = ProxyEndpoint(baseURL: try #require(preset.baseURL),
            model: try #require(preset.defaultModel), style: preset.format)
        await engine.configureModel(id: LocalModel.route, provider: ProxyModelProvider(endpoint: endpoint, session: session))
        let denied = try await engine.actionRegistry()
        #expect(await denied.invoke(call, context: context).failure == .denied)
        let answer = await allowed.invoke(.init(id: "connected", name: call.name, arguments: call.arguments), context: context)
        #expect(!answer.isError && answer.content.string == "Fresh ✓")
        let consultationOnly = try await engine.actionRegistry { spec, _, _ in
            spec.name == BuiltinAction.askLocalModel.rawValue
        }
        let fetched = await consultationOnly.invoke(.init(id: "consult-fetch", name: call.name,
            arguments: ["text": .string("Get Nvidia's current share price from Yahoo")]), context: context)
        #expect(fetched.content.string?.contains("User declined") == true)
    }
    @Test func localModelSystemDescribesOnlyRoutableToolsAndRetainsExecutionHistory() throws {
        let turns = [ModelTurn(role: .system, content: "Use concise replies."),
            .init(role: .user, content: "Where am I?"),
            .init(role: .assistant, toolCalls: [.init(id: "pwd", name: BuiltinAction.commandRun.rawValue, arguments: ["command": .string("pwd")])]),
            .init(role: .tool, toolResults: [.init(callID: "pwd", content: .object(["output": .string("/observed"), "exitCode": .number(0)]))]),
            .init(role: .user, content: "What did that return?")]
        let tools = [ActionSpec(name: BuiltinAction.commandRun.rawValue, description: "Run Bash", effect: .process, fields: [:]),
            ActionSpec(name: BuiltinAction.webFetch.rawValue, description: "HTTPS fetch", effect: .network, fields: [:])]
        let request = ModelRequest(messages: turns, tools: tools)
        let data = try ModelRequestBody.encode(request, model: "fixture", style: .chatJimmy)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let options = try #require(body["chatOptions"] as? [String: Any])
        let system = try #require(options["systemPrompt"] as? String)
        #expect(system.hasPrefix("Use concise replies."))
        #expect(system.contains("web_fetch"))
        #expect(system.contains(BuiltinAction.commandRun.rawValue))
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages.first?["content"] == "Where am I?")
        #expect(messages.contains { $0["role"] == "user" && $0["content"]?.contains("observed") == true })
    }

    @Test func chatJimmyPresetSendsChatAndDecodesUsage() async throws {
        let preset = ConnectionPreset.chatJimmy
        #expect(preset.title == "LocalModel")
        #expect(preset.routingName == "ChatJimmy")
        let model = try #require(preset.defaultModel)
        let endpoint = ProxyEndpoint(baseURL: try #require(preset.baseURL), model: model,
            style: preset.format, apiKey: "unused")
        let urlRequest = try endpoint.request("chat")
        #expect(urlRequest.url?.absoluteString == "https://chatjimmy.ai/api/chat")
        #expect(urlRequest.value(forHTTPHeaderField: "Authorization") == nil)
        let turns = [ChatTurn(role: .system, content: "Be brief"),
                     ChatTurn(role: .developer, content: "Use English"),
                     ChatTurn(role: .user, content: "hi")]
        let data = try ModelRequestBody.encode(turns, model: model, style: preset.format)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let options = try #require(body["chatOptions"] as? [String: Any])
        #expect(options["selectedModel"] as? String == "llama3.1-8B")
        #expect(options["systemPrompt"] as? String == "Be brief\n\nUse English")
        #expect(options["topK"] as? Int == 8)
        #expect(body["messages"] as? [[String: String]] == [["role": "user", "content": "hi"]])
        #expect(body["attachment"] is NSNull)
        let headers = [
            "Accept": "*/*", "Accept-Language": "en-GB,en-US;q=0.9,en;q=0.8",
            "Content-Type": "application/json", "DNT": "1", "Priority": "u=1, i",
            "Origin": "https://chatjimmy.ai", "Referer": "https://chatjimmy.ai/",
            "Sec-CH-UA": #""Chromium";v="158", "Not.A/Brand";v="24", "Google Chrome";v="158""#,
            "Sec-CH-UA-Mobile": "?0", "Sec-CH-UA-Platform": #""macOS""#,
            "Sec-Fetch-Dest": "empty", "Sec-Fetch-Mode": "cors", "Sec-Fetch-Site": "same-origin",
            "Sec-GPC": "1",
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36",
        ]
        for (name, value) in headers {
            #expect(urlRequest.value(forHTTPHeaderField: name) == value)
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = ProxyModelProvider(endpoint: endpoint, session: session)
        #expect(provider.supportsTools)
        #expect(try await provider.models() == [model])
        var reply = "", input = 0, output = 0
        for try await event in provider.stream(turns) {
            switch event {
            case .text(let value): reply += value
            case .usage(let i, let o): input = i; output = o
            case .localModelPrompt(let prompt):
                #expect(prompt.systemPrompt == options["systemPrompt"] as? String)
                #expect(prompt.toolInstruction == nil)
            case .decodeRate(let rate): #expect(rate == 17_000)
            default: Issue.record("Unexpected ChatJimmy event")
            }
        }
        #expect(reply == "Hi ✓")
        #expect(input == 12 && output == 3)
    }

    @Test(arguments: [ProxyStyle.openAI, ProxyStyle.anthropic, ProxyStyle.responses])
    func streamsBothProxyProtocols(style: ProxyStyle) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = ProxyModelProvider(
            endpoint: ProxyEndpoint(
                baseURL: "https://fixture.invalid/v1", model: "fixture", style: style),
            session: session)
        var text = ""
        var tokens = 0
        for try await event in provider.stream([ChatTurn(role: .user, content: "test")]) {
            switch event {
            case .text(let value): text += value
            case .usage(let input, let output): tokens += input + output
            case .localModelPrompt, .agentRoundPrompt: Issue.record("Unexpected prompt event on another provider")
            case .toolCall, .providerItems, .connectionUsage, .decodeRate, .thinkingSummary, .thinkingSummaryEnded: break
            }
        }
        #expect(text == (style == .anthropic ? "Hello Claude ✓" : "Hello ChatGPT ✓"))
        #expect(tokens == 8)
    }

    @Test func rejectsCredentialsAndInsecureRemoteURLs() {
        for base in [
            "http://remote.example/v1", "https://user:secret@example.com/v1",
            "https://example.com/v1?key=secret",
        ] {
            #expect(throws: (any Error).self) {
                try ProxyEndpoint(baseURL: base, model: "x", style: .openAI).url("models")
            }
        }
    }

    @Test(arguments: [ConnectionPreset.chatGPT, .chatJimmy])
    func retainsModelOutputAndUsageInTree(preset: ConnectionPreset) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let engine = try WorkspaceEngine()
        let provider = ProxyModelProvider(
            endpoint: ProxyEndpoint(
                baseURL: try #require(preset.baseURL), model: preset.defaultModel ?? "fixture", style: preset.format),
            session: session)
        await engine.configureModel(id: preset.routingName, provider: RoundRobinModelProvider([provider]))
        var parent = try #require(await engine.snapshot().primaryWorkspace?.id)
        if preset == .chatJimmy {
            let file = try #require(await engine.send(.create(parentID: parent, title: "main.zh",
                content: .note(body: "Selected file content"))))
            parent = try #require(await engine.send(.create(parentID: file, title: "Blank chat", content: .conversation)))
        }
        let id = try #require(
            await engine.send(
                .send(
                    parentID: parent, text: preset == .chatJimmy ? "hi what is up" : "Hello",
                    providerID: preset.routingName)))
        for _ in 0..<100 {
            let node = await engine.snapshot().node(id)
            if node?.status == .complete { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let node = try #require(await engine.snapshot().node(id))
        #expect(node.content.text == (preset == .chatJimmy ? "Hi ✓" : "Hello ChatGPT ✓"))
        #expect(node.metrics.tokens == (preset == .chatJimmy ? 15 : 8))
        #expect(node.status == .complete)
        if preset == .chatJimmy {
            let followUp = try #require(await engine.send(.send(
                parentID: id, text: "What did you say?", providerID: preset.routingName)))
            for _ in 0..<100 {
                if await engine.snapshot().node(followUp)?.status == .complete { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let secondReply = try #require(await engine.snapshot().node(followUp))
            #expect(secondReply.content.text == "I said Hi ✓")
            let fresh = try #require(await engine.send(.create(parentID: followUp,
                title: "New conversation", content: .conversation)))
            let freshReply = try #require(await engine.send(.send(parentID: fresh, text: "Fresh chat",
                providerID: preset.routingName)))
            for _ in 0..<100 {
                if await engine.snapshot().node(freshReply)?.status == .complete { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(await engine.snapshot().node(freshReply)?.content.text == "Fresh ✓")
        }
        let serialized = try WireCodec.encoder().encode(await engine.snapshot())
        #expect(!String(decoding: serialized, as: UTF8.self).contains("Authorization"))
    }
}
