import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime

private struct ActionModel: ModelProvider {
    let call: ActionCall
    var narrates = false
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            if request.messages.last?.role == .tool {
                if narrates { continuation.yield(.thinkingSummary("Check the result.")) }
                let failed = request.messages.last?.toolResults.first?.isError ?? true
                continuation.yield(
                    .text(failed ? "Action was declined or failed." : "Action finished."))
            } else {
                if narrates {
                    continuation.yield(.thinkingSummary("Find the item."))
                    continuation.yield(.thinkingSummaryEnded)
                    continuation.yield(.text("I’ll rename it."))
                }
                continuation.yield(.toolCall(call))
            }
            continuation.yield(.usage(input: 7, output: 3))
            continuation.finish()
        }
    }
}

private struct RoutineRiskClassifier: ActionRiskClassifying {
    func classify(_ input: String) async throws -> ActionRiskDecision {
        ActionRiskDecision(level: .l2, confidence: 1, reason: "Fixture", classifier: "fixture")
    }
}

struct ToolCallingTests {
    @Test func yoloExecutesValidatedActionsWithoutApprovalPrompts() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let target = try #require(await engine.send(
            .create(parentID: workspace, title: "Before", content: .note(body: "Body"))))
        await engine.configureModel(id: "yolo-fixture", provider: ActionModel(call: .init(
            id: "rename-yolo", name: "resource_rename",
            arguments: ["resourceID": .string(target), "title": .string("After")]), narrates: true))
        let run = try #require(await engine.send(.send(parentID: workspace,
            text: "Rename this", providerID: "yolo-fixture", approvalMode: .yolo)))
        let reply = try await completed(engine, id: run)
        #expect(reply.status == .complete)
        #expect(reply.modelTurns?.map(\.content) == ["I’ll rename it.", "", "Action finished."])
        #expect(reply.modelRoundThinking == [
            0: .init(text: "Find the item."),
            2: .init(text: "Check the result."),
        ])
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(target)?.title == "After")
        #expect(snapshot.hostRequests?.isEmpty != false)
        #expect(!ApprovalMode.yolo.requiresShellApproval("rm example", remote: true))
        #expect(try JSONDecoder().decode(ApprovalMode.self,
            from: JSONEncoder().encode(ApprovalMode.yolo)) == .yolo)
    }

    @Test func conversationReferencesDoNotRepeatMessagesAlreadyInHistory() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let user = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Hi", content: .message(role: .user, body: "hi"))))
        let answer = try #require(
            await engine.send(
                .create(
                    parentID: user, title: "Answer",
                    content: .message(role: .assistant, body: "Greeting already in history"))))
        let note = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Context note",
                    content: .note(body: "Keep this attached note"))))
        await engine.configureModel(id: "last-message", provider: LastMessageEchoModel())
        let run = try #require(
            await engine.send(
                .send(
                    parentID: answer, text: "Find my project", providerID: "last-message",
                    contextIDs: [answer, note])))
        let reply = try await completed(engine, id: run)
        #expect(reply.content.text.contains("Keep this attached note"))
        #expect(!reply.content.text.contains("Greeting already in history"))
        await engine.shutdown()
    }
    @Test func remoteConversationSuppliesItsHostAndDirectoryToTheModel() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let machine = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Server", content: .machine(host: "test-server"))))
        let directory = try #require(
            await engine.send(
                .create(parentID: machine, title: "App", content: .directory(path: "/srv/app"))))
        let chat = try #require(
            await engine.send(.create(parentID: directory, title: "Chat", content: .conversation)))
        await engine.configureModel(id: "context-recorder", provider: SystemPromptEchoModel())
        let replyID = try #require(
            await engine.send(
                .send(parentID: chat, text: "Show server metrics", providerID: "context-recorder")))
        let reply = try await completed(engine, id: replyID)
        #expect(reply.status == .complete)
        #expect(reply.content.text.contains("Machine resource ID: " + machine))
        #expect(reply.content.text.contains("Host: test-server"))
        #expect(reply.content.text.contains("Working directory on that host: /srv/app"))
        await engine.shutdown()
    }

    @Test func emptyModelTurnFailsInsteadOfClaimingCompletion() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.configureModel(id: "empty", provider: EmptyReplyModel())
        let replyID = try #require(
            await engine.send(
                .send(parentID: workspace, text: "Show SSH statistics", providerID: "empty")))
        let reply = try await completed(engine, id: replyID)
        #expect(reply.status == .failed)
        #expect(reply.output.contains(Agent.emptyResponseMessage))
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(reply.parentID)?.content.text == "Show SSH statistics")
        #expect(snapshot.children(of: replyID).isEmpty)
        await engine.shutdown()
    }

    @Test func emptyFollowUpReportsCompletedActions() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let target = try #require(
            await engine.send(
                .create(parentID: workspace, title: "Before", content: .note(body: "Body"))))
        let call = ActionCall(
            id: "rename-empty-followup", name: "resource_rename",
            arguments: ["resourceID": .string(target), "title": .string("After")])
        await engine.configureModel(id: "empty-followup", provider: EmptyFollowUpModel(call: call))
        await engine.configureRiskClassifier(
            id: "empty-followup", classifier: RoutineRiskClassifier())
        let replyID = try #require(
            await engine.send(
                .send(
                    parentID: workspace, text: "Rename", providerID: "empty-followup",
                    approvalMode: .automatic)))
        let reply = try await completed(engine, id: replyID)
        #expect(reply.status == .failed)
        #expect(reply.output.contains("finished 1 action(s) but returned no follow-up message"))
        #expect(reply.modelTurns?.last?.toolResults.count == 1)
        #expect(await engine.snapshot().node(target)?.title == "After")
        await engine.shutdown()
    }

    @Test func completedOutputRecoversMissingTextDeltasWithoutDuplicates() throws {
        let message: [String: Any] = [
            "type": "message", "role": "assistant",
            "content": [["type": "output_text", "text": "Stats are ready."]],
        ]
        for prefix in ["", "Stats ", "Stats are ready."] {
            var decoder = ToolStreamDecoder(style: .responses)
            if !prefix.isEmpty {
                _ = try decoder.consume(
                    JSONSerialization.data(withJSONObject: [
                        "type": "response.output_text.delta", "delta": prefix,
                    ]))
            }
            _ = try decoder.consume(
                JSONSerialization.data(withJSONObject: [
                    "type": "response.completed", "response": ["output": [message]],
                ]))
            let events = try decoder.finish()
            let suffix = events.compactMap { if case .text(let text) = $0 { text } else { nil } }
                .joined()
            #expect(prefix + suffix == "Stats are ready.")
        }
    }

    @Test func completedItemsRecoverTextWhenFinalOutputIsEmptyWithoutRevivingTools() throws {
        let message: [String: Any] = [
            "type": "message", "role": "assistant",
            "content": [["type": "output_text", "text": "Stats are ready."]],
        ]
        let omittedTool: [String: Any] = [
            "type": "function_call", "call_id": "omitted", "name": "command_run", "arguments": "{}",
        ]
        for prefix in ["", "Stats ", "Stats are ready."] {
            var decoder = ToolStreamDecoder(style: .responses)
            if !prefix.isEmpty {
                _ = try decoder.consume(
                    JSONSerialization.data(withJSONObject: [
                        "type": "response.output_text.delta", "delta": prefix,
                    ]))
            }
            _ = try decoder.consume(
                JSONSerialization.data(withJSONObject: [
                    "type": "response.output_item.done", "output_index": 0, "item": message,
                ]))
            _ = try decoder.consume(
                JSONSerialization.data(withJSONObject: [
                    "type": "response.output_item.done", "output_index": 1, "item": omittedTool,
                ]))
            _ = try decoder.consume(
                JSONSerialization.data(withJSONObject: [
                    "type": "response.completed",
                    "response": ["status": "completed", "output": []],
                ]))
            let events = try decoder.finish()
            let suffix = events.compactMap { if case .text(let text) = $0 { text } else { nil } }
                .joined()
            #expect(prefix + suffix == "Stats are ready.")
            #expect(!events.contains { if case .toolCall = $0 { true } else { false } })
        }
    }

    @Test func unfinishedAddedItemCannotBecomeAReply() throws {
        var decoder = ToolStreamDecoder(style: .responses)
        let message: [String: Any] = [
            "type": "message", "role": "assistant",
            "content": [["type": "output_text", "text": "Not completed"]],
        ]
        _ = try decoder.consume(
            JSONSerialization.data(withJSONObject: [
                "type": "response.output_item.added", "output_index": 0, "item": message,
            ]))
        _ = try decoder.consume(
            JSONSerialization.data(withJSONObject: [
                "type": "response.completed", "response": ["output": []],
            ]))
        let events = try decoder.finish()
        #expect(!events.contains { if case .text = $0 { true } else { false } })
    }

    @Test func modelCanRemoveSavedHistoryWithPolicyAndStructuredResult() async throws {
        for policy in [ApprovalMode.automatic, .ask] {
            let engine = try WorkspaceEngine(),
                workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
            let target = try #require(
                await engine.send(
                    .create(
                        parentID: workspace, title: "Old command",
                        content: .process(command: "printf Connected"))))
            let call = ActionCall(
                id: "remove", name: "resource_remove",
                arguments: ["resourceIDs": .array([.string(target)])])
            await engine.configureModel(id: "remover", provider: ActionModel(call: call))
            let reply = try #require(
                await engine.send(
                    .send(
                        parentID: workspace, text: "Remove the old command", providerID: "remover",
                        approvalMode: policy)))
            let request = try await pending(engine)
            #expect(await engine.snapshot().node(target) != nil)
            try await engine.answerHostRequest(id: request.id, approved: false)
            let result = try await completed(engine, id: reply), snapshot = await engine.snapshot()
            #expect(snapshot.node(target) != nil)
            #expect(result.content.text == "Action was declined or failed.")
            #expect(snapshot.hostRequests?.isEmpty != false)
            await engine.shutdown()
        }
    }
    func decode(_ events: [[String: Any]], style: ProxyStyle, done: Bool = false) throws
        -> [ModelEvent]
    {
        var decoder = ToolStreamDecoder(style: style)
        for event in events {
            let partial = try decoder.consume(JSONSerialization.data(withJSONObject: event))
            #expect(
                !partial.contains {
                    if case .toolCall = $0 { return true }
                    return false
                })
        }
        if done { decoder.markDone() }
        return try decoder.finish()
    }
    func call(in events: [ModelEvent]) throws -> ActionCall {
        try #require(
            events.compactMap { if case .toolCall(let call) = $0 { call } else { nil } }.first)
    }
    @Test func responsesRetainsReasoningAndAssemblesArguments() throws {
        let item: [String: Any] = [
            "type": "function_call", "call_id": "call1", "name": "resource_read",
            "arguments": "{\"resourceID\":\"local\"}",
        ]
        let reasoning: [String: Any] = [
            "type": "reasoning", "id": "r1", "summary": [], "encrypted_content": "opaque-signature",
        ]
        let events = try decode(
            [
                [
                    "type": "response.output_item.added", "output_index": 1,
                    "item": [
                        "type": "function_call", "call_id": "call1", "name": "resource_read",
                        "arguments": "",
                    ],
                ],
                [
                    "type": "response.function_call_arguments.delta", "output_index": 1,
                    "delta": "{\"resourceID\":",
                ],
                [
                    "type": "response.function_call_arguments.delta", "output_index": 1,
                    "delta": "\"local\"}",
                ],
                ["type": "response.completed", "response": ["output": [reasoning, item]]],
            ], style: .responses)
        #expect(try call(in: events).arguments["resourceID"] == .string("local"))
        let native = try #require(
            events.compactMap { if case .providerItems(_, let items) = $0 { items } else { nil } }
                .first)
        let history = [
            ModelTurn(
                role: .assistant, toolCalls: [try call(in: events)], providerFormat: .responses,
                providerItems: native),
            ModelTurn(
                role: .tool, toolResults: [ActionResult(callID: "call1", content: .string("ok"))]),
        ]
        let json = try #require(
            JSONSerialization.jsonObject(
                with: ModelRequestBody.encode(
                    ModelRequest(messages: history), model: "test", style: .responses))
                as? [String: Any])
        let input = try #require(json["input"] as? [[String: Any]])
        #expect(input.count == 3)
        #expect(input[0]["encrypted_content"] as? String == "opaque-signature")
        #expect(input[2]["type"] as? String == "function_call_output")
    }
    @Test func chatCompletionsAssemblesInterleavedCalls() throws {
        let events = try decode(
            [
                [
                    "choices": [
                        [
                            "delta": [
                                "tool_calls": [
                                    [
                                        "index": 0, "id": "one",
                                        "function": [
                                            "name": "resource_read",
                                            "arguments": "{\"resourceID\":",
                                        ],
                                    ],
                                    [
                                        "index": 1, "id": "two",
                                        "function": [
                                            "name": "resource_list",
                                            "arguments": "{\"resourceID\":\"b\"}",
                                        ],
                                    ],
                                ]
                            ]
                        ]
                    ]
                ],
                [
                    "choices": [
                        [
                            "delta": [
                                "tool_calls": [["index": 0, "function": ["arguments": "\"a\"}"]]]
                            ]
                        ]
                    ]
                ],
            ], style: .openAI, done: true)
        let calls = events.compactMap { if case .toolCall(let call) = $0 { call } else { nil } }
        #expect(calls.map(\.id) == ["one", "two"])
        #expect(calls[0].arguments["resourceID"] == .string("a"))
    }
    @Test func claudePreservesThinkingAndSignedToolUse() throws {
        let events = try decode(
            [
                [
                    "type": "content_block_start", "index": 0,
                    "content_block": ["type": "thinking", "thinking": "", "signature": ""],
                ],
                [
                    "type": "content_block_delta", "index": 0,
                    "delta": ["type": "thinking_delta", "thinking": "private"],
                ],
                [
                    "type": "content_block_delta", "index": 0,
                    "delta": ["type": "signature_delta", "signature": "signed"],
                ],
                ["type": "content_block_stop", "index": 0],
                [
                    "type": "content_block_start", "index": 1,
                    "content_block": [
                        "type": "tool_use", "id": "c", "name": "resource_read", "input": [:],
                    ],
                ],
                [
                    "type": "content_block_delta", "index": 1,
                    "delta": [
                        "type": "input_json_delta", "partial_json": "{\"resourceID\":\"a\"}",
                    ],
                ],
                ["type": "content_block_stop", "index": 1],
                ["type": "message_stop"],
            ], style: .anthropic)
        #expect(try call(in: events).id == "c")
        let native = try #require(
            events.compactMap { if case .providerItems(_, let items) = $0 { items } else { nil } }
                .first)
        #expect(
            native[0]
                == .object([
                    "type": .string("thinking"), "thinking": .string("private"),
                    "signature": .string("signed"),
                ]))
        let turns = [
            ModelTurn(
                role: .assistant, toolCalls: [try call(in: events)], providerFormat: .anthropic,
                providerItems: native),
            ModelTurn(
                role: .tool,
                toolResults: [ActionResult(callID: "c", content: .string("denied"), isError: true)]),
        ]
        let body = try #require(
            JSONSerialization.jsonObject(
                with: ModelRequestBody.encode(
                    ModelRequest(messages: turns), model: "test", style: .anthropic))
                as? [String: Any])
        let messages = try #require(body["messages"] as? [[String: Any]])
        let results = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(results[0]["is_error"] as? Bool == true)
    }
    @Test func incompleteMalformedAndTruncatedCallsCannotRun() throws {
        #expect(throws: (any Error).self) {
            try decode(
                [
                    [
                        "choices": [
                            [
                                "delta": [
                                    "tool_calls": [
                                        [
                                            "index": 0, "id": "a",
                                            "function": [
                                                "name": "resource_read", "arguments": "{}",
                                            ],
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ], style: .openAI)
        }
        #expect(throws: (any Error).self) {
            try decode(
                [
                    [
                        "choices": [
                            [
                                "delta": [
                                    "tool_calls": [
                                        [
                                            "index": 0, "id": "a",
                                            "function": [
                                                "name": "resource_read", "arguments": "{broken",
                                            ],
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ], style: .openAI, done: true)
        }
        #expect(throws: (any Error).self) {
            try decode([["choices": [["finish_reason": "length"]]]], style: .openAI, done: true)
        }
    }
    func pending(_ engine: WorkspaceEngine) async throws -> HostRequest {
        for _ in 0..<200 {
            if let request = await engine.snapshot().hostRequests?.first { return request }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("No host request arrived")
    }
    func completed(_ engine: WorkspaceEngine, id: String) async throws -> ResourceNode {
        for _ in 0..<200 {
            if let node = await engine.snapshot().node(id), node.status != .running { return node }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Run did not finish")
    }
    @Test func approvedActionMutatesRealStateAndPersistsStructuredHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("state.json"),
            engine = try WorkspaceEngine(file: file)
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let target = try #require(
            await engine.send(
                .create(parentID: workspace, title: "Before", content: .note(body: "Body"))))
        let action = ActionCall(
            id: "rename1", name: "resource_rename",
            arguments: ["resourceID": .string(target), "title": .string("After")])
        await engine.configureModel(id: "test", provider: ActionModel(call: action))
        let run = try #require(
            await engine.send(
                .send(
                    parentID: workspace, text: "Rename the note", providerID: "test",
                    approvalMode: .ask)))
        let request = try await pending(engine)
        #expect(await engine.snapshot().node(target)?.title == "Before")
        let session = DaemonSession(engine: engine)
        let response = await session.handle(
            WireRequest(
                id: "approve", operation: .answerHostRequest(id: request.id, approved: true)))
        #expect(response.error == nil)
        let reply = try await completed(engine, id: run)
        #expect(reply.status == .complete)
        #expect(reply.content.text == "Action finished.")
        #expect(reply.metrics.tokens == 20)
        #expect(await engine.snapshot().node(target)?.title == "After")
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: file), snapshot = await restored.snapshot()
        #expect(snapshot.node(run)?.modelTurns?.count == 3)
        #expect(snapshot.hostRequests?.isEmpty != false)
        let roots = Set(ConversationDocument.roots(in: snapshot).map(\.id))
        let conversation = try #require(snapshot.ancestors(of: run).last { roots.contains($0.id) })
        let doc = ConversationDocument.make(root: conversation, snapshot: snapshot)
        #expect(doc.messages.flatMap(\.content).contains(where: { $0.call == action }))
        #expect(doc.messages.flatMap(\.content).contains(where: { $0.result?.callID == action.id }))
        #expect(
            !doc.messages.contains(where: {
                $0.id != run && $0.role == .tool && $0.content.first?.text == action.name
            }))
    }
    @Test func denialReturnsResultWithoutMutation() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.configureModel(
            id: "test",
            provider: ActionModel(
                call: ActionCall(
                    id: "deny", name: "resource_rename",
                    arguments: ["resourceID": .string(workspace), "title": .string("Wrong")])))
        let run = try #require(
            await engine.send(.send(parentID: workspace, text: "Rename", providerID: "test")))
        let request = try await pending(engine)
        try await engine.answerHostRequest(id: request.id, approved: false)
        let reply = try await completed(engine, id: run)
        #expect(reply.content.text == "Action was declined or failed.")
        #expect(reply.modelTurns?[1].toolResults.first?.failure == .denied)
        #expect(await engine.snapshot().node(workspace)?.title != "Wrong")
    }
    @Test func cancellationWithdrawsApprovalAndSealsHistory() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.configureModel(
            id: "test",
            provider: ActionModel(
                call: ActionCall(
                    id: "cancel", name: "resource_rename",
                    arguments: ["resourceID": .string(workspace), "title": .string("Wrong")])))
        let run = try #require(
            await engine.send(.send(parentID: workspace, text: "Rename", providerID: "test")))
        let request = try await pending(engine)
        _ = try await engine.send(.cancel(id: run))
        try await engine.answerHostRequest(id: request.id, approved: true)
        let reply = try await completed(engine, id: run)
        #expect(reply.status == .cancelled)
        #expect(reply.modelTurns?.last?.toolResults.first?.failure == .cancelled)
        #expect(await engine.snapshot().hostRequests?.isEmpty == true)
        #expect(await engine.snapshot().node(workspace)?.title != "Wrong")
    }
    @Test func uiActionWaitsForDesktopAcknowledgement() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.configureModel(
            id: "test",
            provider: ActionModel(
                call: ActionCall(
                    id: "ui", name: "ui_open",
                    arguments: ["resourceID": .string(workspace), "view": .string("markdown")])))
        let run = try #require(
            await engine.send(
                .send(parentID: workspace, text: "Show workspace", providerID: "test")))
        let request = try await pending(engine)
        if case .present(let id, let view) = request.kind {
            #expect(id == workspace)
            #expect(view == .markdown)
        } else {
            Issue.record("Expected a presentation request")
        }
        #expect(await engine.snapshot().node(run)?.status == .running)
        try await engine.answerHostRequest(id: request.id, approved: true)
        #expect(try await completed(engine, id: run).status == .complete)
    }
    @Test func aiPaneArrangementRequiresDesktopAcknowledgement() async throws {
        for acknowledged in [true, false] {
            let engine = try WorkspaceEngine(),
                workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
            let changes =
                #"[{"operation":"move","pane":"navigation","position":"right","ratio":0.2}]"#
            let action = ActionCall(
                id: "arrange", name: BuiltinAction.uiArrange.rawValue,
                arguments: [ActionField.changesJSON.rawValue: .string(changes)])
            await engine.configureModel(id: "arranger", provider: ActionModel(call: action))
            let run = try #require(
                await engine.send(
                    .send(
                        parentID: workspace, text: "Put the sidebar on the right",
                        providerID: "arranger")))
            let request = try await pending(engine)
            if case .arrange(let arrangement) = request.kind {
                #expect(arrangement.changes.first?.pane == "navigation")
            } else {
                Issue.record("Expected a pane arrangement request")
            }
            #expect(await engine.snapshot().node(run)?.status == .running)
            let session = DaemonSession(engine: engine)
            let response = await session.handle(
                WireRequest(
                    id: "arrangement-answer",
                    operation: .answerHostRequest(id: request.id, approved: acknowledged)))
            #expect(response.error == nil)
            let reply = try await completed(engine, id: run)
            #expect(reply.modelTurns?[1].toolResults.first?.isError == !acknowledged)
            #expect(
                reply.content.text
                    == (acknowledged ? "Action finished." : "Action was declined or failed."))
            await engine.shutdown()
        }
    }

    @Test func outOfScopeActionNeverRequestsApproval() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let outside = try #require(
            await engine.send(.create(parentID: nil, title: "Outside", content: .workspace)))
        await engine.configureModel(
            id: "test",
            provider: ActionModel(
                call: ActionCall(
                    id: "outside", name: "resource_rename",
                    arguments: ["resourceID": .string(outside), "title": .string("Wrong")])))
        let run = try #require(
            await engine.send(.send(parentID: workspace, text: "Rename", providerID: "test")))
        let reply = try await completed(engine, id: run)
        #expect(reply.modelTurns?[1].toolResults.first?.isError == true)
        #expect(await engine.snapshot().hostRequests?.isEmpty == true)
        #expect(await engine.snapshot().node(outside)?.title == "Outside")
    }
}

private struct LastMessageEchoModel: ModelProvider {
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream {
            $0.yield(.text(messages.last?.content ?? ""))
            $0.finish()
        }
    }
}

private struct SystemPromptEchoModel: ModelProvider {
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.text(messages.first?.content ?? "Missing system prompt"))
            continuation.finish()
        }
    }
}

private struct EmptyReplyModel: ModelProvider {
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.usage(input: 8, output: 0))
            continuation.finish()
        }
    }
}

private final class ToolLoopProtocol: URLProtocol, @unchecked Sendable {
    private enum ToolFormat { case responses, openAI, anthropic }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let data: Data
            if let body = request.httpBody {
                data = body
            } else if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var value = Data(), bytes = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let n = stream.read(&bytes, maxLength: bytes.count)
                    guard n > 0 else { break }
                    value.append(contentsOf: bytes.prefix(n))
                }
                data = value
            } else {
                throw WorkspaceError.invalid("No request body")
            }
            let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect((json["tools"] as? [Any])?.isEmpty == false)
            let style: ToolFormat =
                request.url!.lastPathComponent == "responses"
                ? .responses : (request.url!.lastPathComponent == "messages" ? .anthropic : .openAI)
            let target = request.url!.pathComponents[2]
            let messages =
                (json[style == .responses ? "input" : "messages"] as? [[String: Any]]) ?? []
            let results: [[String: Any]]
            switch style {
            case .responses:
                results = messages.filter { $0["type"] as? String == "function_call_output" }
            case .openAI: results = messages.filter { $0["role"] as? String == "tool" }
            case .anthropic:
                results = messages.flatMap { ($0["content"] as? [[String: Any]]) ?? [] }
                    .filter { $0["type"] as? String == "tool_result" }
            }
            let isResult = !results.isEmpty
            if isResult {
                try #require(results.count == 1)
                let result = results[0]
                let idKey =
                    style == .responses
                    ? "call_id" : (style == .openAI ? "tool_call_id" : "tool_use_id")
                try #require(result[idKey] as? String == "http-call")
                let output = try #require(
                    result[style == .responses ? "output" : "content"] as? String)
                let decoded = try JSONDecoder().decode(ActionResult.self, from: Data(output.utf8))
                try #require(decoded.callID == "http-call" && !decoded.isError)
                try #require(decoded.content == .object(["renamed": .string(target)]))
            }
            let args = String(
                decoding: try JSONSerialization.data(withJSONObject: [
                    "resourceID": target, "title": "HTTP renamed",
                ]), as: UTF8.self)
            let events: [[String: Any]]
            if isResult {
                switch style {
                case .responses:
                    events = [
                        ["type": "response.output_text.delta", "delta": "Done over HTTP"],
                        [
                            "type": "response.completed",
                            "response": [
                                "output": [
                                    [
                                        "type": "message", "role": "assistant",
                                        "content": [
                                            [
                                                "type": "output_text", "text": "Done over HTTP",
                                                "annotations": [],
                                            ]
                                        ],
                                    ]
                                ]
                            ],
                        ],
                    ]
                case .openAI:
                    events = [
                        [
                            "choices": [
                                ["delta": ["content": "Done over HTTP"], "finish_reason": "stop"]
                            ]
                        ]
                    ]
                case .anthropic:
                    events = [
                        [
                            "type": "content_block_delta",
                            "delta": ["type": "text_delta", "text": "Done over HTTP"],
                        ], ["type": "message_stop"],
                    ]
                }
            } else {
                switch style {
                case .responses:
                    events = [
                        [
                            "type": "response.output_item.done", "output_index": 0,
                            "item": [
                                "type": "function_call", "id": "fc-http", "call_id": "http-call",
                                "name": "resource_rename", "arguments": args, "status": "completed",
                            ],
                        ],
                        [
                            "type": "response.completed",
                            "response": ["status": "completed", "output": []],
                        ],
                    ]
                case .openAI:
                    events = [
                        [
                            "choices": [
                                [
                                    "delta": [
                                        "tool_calls": [
                                            [
                                                "index": 0, "id": "http-call", "type": "function",
                                                "function": [
                                                    "name": "resource_rename", "arguments": args,
                                                ],
                                            ]
                                        ]
                                    ], "finish_reason": "tool_calls",
                                ]
                            ]
                        ]
                    ]
                case .anthropic:
                    events = [
                        [
                            "type": "content_block_start", "index": 0,
                            "content_block": [
                                "type": "tool_use", "id": "http-call", "name": "resource_rename",
                                "input": [:],
                            ],
                        ],
                        [
                            "type": "content_block_delta", "index": 0,
                            "delta": ["type": "input_json_delta", "partial_json": args],
                        ], ["type": "content_block_stop", "index": 0], ["type": "message_stop"],
                    ]
                }
            }
            let body =
                try events.map {
                    "data: "
                        + String(
                            decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self)
                        + "\n\n"
                }.joined() + (style == .openAI ? "data: [DONE]\n\n" : "")
            client?.urlProtocol(
                self,
                didReceive: HTTPURLResponse(
                    url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"])!,
                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

extension ToolCallingTests {
    @Test(arguments: [ProxyStyle.responses, .openAI, .anthropic])
    func realAdapterLoopExecutesAndReturnsResult(style: ProxyStyle) async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let target = try #require(
            await engine.send(
                .create(parentID: workspace, title: "Original", content: .note(body: "Text"))))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ToolLoopProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = ProxyModelProvider(
            endpoint: ProxyEndpoint(
                baseURL: "https://fixture.invalid/v1/" + target, model: "fixture", style: style),
            session: session)
        await engine.configureModel(id: "fixture", provider: provider)
        await engine.configureRiskClassifier(id: "fixture", classifier: RoutineRiskClassifier())
        let run = try #require(
            await engine.send(
                .send(
                    parentID: workspace, text: "Rename this", providerID: "fixture",
                    approvalMode: .automatic)))
        let reply = try await completed(engine, id: run)
        #expect(reply.status == .complete)
        #expect(reply.content.text == "Done over HTTP")
        #expect(await engine.snapshot().node(target)?.title == "HTTP renamed")
        #expect(reply.modelTurns?.count == 3)
    }
    @Test func queuedActionRevalidatesScopeAfterApproval() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let target = try #require(
            await engine.send(
                .create(parentID: workspace, title: "Original", content: .note(body: "Text"))))
        await engine.configureModel(
            id: "fixture",
            provider: ActionModel(
                call: ActionCall(
                    id: "moved", name: "resource_rename",
                    arguments: ["resourceID": .string(target), "title": .string("Wrong")])))
        let run = try #require(
            await engine.send(
                .send(parentID: workspace, text: "Rename this", providerID: "fixture")))
        let request = try await pending(engine)
        _ = try await engine.send(.move(id: target, parentID: nil))
        try await engine.answerHostRequest(id: request.id, approved: true)
        _ = try await completed(engine, id: run)
        #expect(await engine.snapshot().node(target)?.title == "Original")
    }
}

private struct EmptyFollowUpModel: ModelProvider {
    let call: ActionCall
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            if messages.last?.role != .tool { continuation.yield(.toolCall(call)) }
            continuation.finish()
        }
    }
}
