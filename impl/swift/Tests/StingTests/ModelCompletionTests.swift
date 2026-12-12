import Foundation
import Testing
import StingProviders

struct ModelCompletionTests {
    @Test func publicThinkingDeltasAreSeparateFromAnswerText() throws {
        for (style, json): (ProxyStyle, String) in [
            (.responses, #"{"type":"response.reasoning_summary_text.delta","delta":"Checking files"}"#),
            (.openAI, #"{"choices":[{"delta":{"reasoning_content":"Checking files","content":null}}]}"#),
            (.anthropic, #"{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"Checking files"}}"#),
        ] {
            var decoder = ToolStreamDecoder(style: style)
            let events = try decoder.consume(Data(json.utf8))
            #expect(events.compactMap { if case .thinkingSummary(let text) = $0 { text } else { nil } } == ["Checking files"])
            #expect(!events.contains { if case .text = $0 { true } else { false } })
        }
    }
    @Test func completedFunctionCallSurvivesEmptyTerminalOutput() throws {
        var decoder = ToolStreamDecoder(style: .responses)
        let item: [String: Any] = [
            "type": "function_call", "id": "fc_1", "call_id": "call_1", "name": "resource_list",
            "arguments": "{\"resourceID\":\"local\"}", "status": "completed",
        ]
        _ = try consume(
            ["type": "response.output_item.done", "output_index": 0, "item": item],
            decoder: &decoder)
        _ = try consume(
            ["type": "response.completed", "response": ["status": "completed", "output": []]],
            decoder: &decoder)
        let events = try decoder.finish()
        let calls = events.compactMap { if case .toolCall(let call) = $0 { call } else { nil } }
        #expect(calls.count == 1)
        #expect(
            calls.first?.id == "call_1" && calls.first?.arguments["resourceID"]?.string == "local")
        #expect(
            events.contains {
                if case .providerItems(_, let items) = $0 { return items.count == 1 }
                return false
            })
    }
    @Test func unfinishedFunctionCallsCannotUseEmptyOutputFallback() throws {
        for status in ["in_progress", "incomplete", "failed", ""] {
            var decoder = ToolStreamDecoder(style: .responses)
            let item: [String: Any] = [
                "type": "function_call", "call_id": "call_1", "name": "command_run",
                "arguments": "{}", "status": status,
            ]
            _ = try consume(
                ["type": "response.output_item.done", "output_index": 0, "item": item],
                decoder: &decoder)
            _ = try consume(
                ["type": "response.completed", "response": ["status": "completed", "output": []]],
                decoder: &decoder)
            #expect(
                !((try decoder.finish()).contains { if case .toolCall = $0 { true } else { false } })
            )
        }
    }
    @Test func refusalIsAVisibleReplyWithoutDuplicateDeltas() throws {
        for prefix in ["", "I cannot ", "I cannot help with that."] {
            var decoder = ToolStreamDecoder(style: .responses)
            var text = ""
            if !prefix.isEmpty {
                text += try consume(
                    ["type": "response.refusal.delta", "delta": prefix], decoder: &decoder)
            }
            text += try consume(
                [
                    "type": "response.completed",
                    "response": [
                        "status": "completed",
                        "output": [
                            [
                                "type": "message",
                                "content": [
                                    ["type": "refusal", "refusal": "I cannot help with that."]
                                ],
                            ]
                        ],
                    ],
                ], decoder: &decoder)
            text += textIn(try decoder.finish())
            #expect(text == "I cannot help with that.")
        }
    }

    @Test func terminalTextAndPartEventsRecoverMissingItems() throws {
        for terminal: [String: Any] in [
            ["type": "response.output_text.done", "text": "Ready."],
            [
                "type": "response.content_part.done",
                "part": ["type": "output_text", "text": "Ready."],
            ],
            ["type": "response.refusal.done", "refusal": "Ready."],
        ] {
            var decoder = ToolStreamDecoder(style: .responses)
            _ = try consume(terminal, decoder: &decoder)
            _ = try consume(
                ["type": "response.completed", "response": ["status": "completed", "output": []]],
                decoder: &decoder)
            #expect(textIn(try decoder.finish()) == "Ready.")
        }
    }

    @Test func doneEventsAreOrderedAndDoNotDuplicatePartialText() throws {
        var decoder = ToolStreamDecoder(style: .responses)
        let prefix = try consume(
            ["type": "response.output_text.delta", "delta": "First "], decoder: &decoder)
        _ = try consume(
            [
                "type": "response.output_text.done", "output_index": 1, "content_index": 0,
                "text": "second.",
            ], decoder: &decoder)
        _ = try consume(
            [
                "type": "response.output_text.done", "output_index": 0, "content_index": 0,
                "text": "First ",
            ], decoder: &decoder)
        _ = try consume(
            ["type": "response.completed", "response": ["status": "completed"]], decoder: &decoder)
        #expect(prefix + textIn(try decoder.finish()) == "First second.")
    }

    @Test func completedEnvelopeCannotHideNonCompletedStatus() throws {
        for status in ["failed", "incomplete", "cancelled", "in_progress", "unknown-status"] {
            var decoder = ToolStreamDecoder(style: .responses)
            #expect(throws: (any Error).self) {
                try consume(
                    ["type": "response.completed", "response": ["status": status, "output": []]],
                    decoder: &decoder)
            }
            #expect(throws: (any Error).self) { try decoder.finish() }
        }
    }

    @Test func diagnosticsContainMetadataWithoutPayloads() throws {
        var decoder = ToolStreamDecoder(style: .responses)
        _ = try consume(
            ["type": "private-event-content", "value": "private-prompt"], decoder: &decoder)
        _ = try consume(
            ["type": "response.output_text.delta", "delta": "private-reply"], decoder: &decoder)
        _ = try consume(
            [
                "type": "response.completed",
                "response": ["status": "private-status", "output": []],
            ], decoder: &decoder, ignoreError: true)
        let summary = decoder.diagnosticSummary
        #expect(summary.contains("unknown=1"))
        #expect(summary.contains("response.output_text.delta=1"))
        #expect(summary.contains("status=unknown"))
        #expect(!summary.contains("private-"))
    }

    @Test func nullErrorDoesNotRejectValidReply() throws {
        var decoder = ToolStreamDecoder(style: .openAI)
        let text = try consume(
            [
                "error": NSNull(),
                "choices": [["delta": ["content": "Ready."], "finish_reason": "stop"]],
            ], decoder: &decoder)
        #expect(text == "Ready.")
        _ = try decoder.finish()
    }

    @Test func providerFailuresKeepTheirExplanationAndRedactCredentials() throws {
        let failures: [[String: Any]] = [
            ["error": ["message": "Invalid key secret-key\nPlease reconnect."]],
            [
                "type": "response.failed",
                "response": ["error": ["message": "Invalid key secret-key\nPlease reconnect."]],
            ],
            ["type": "error", "message": "Invalid key secret-key\nPlease reconnect."],
        ]
        for failure in failures {
            var decoder = ToolStreamDecoder(style: .responses, apiKey: "secret-key")
            do {
                _ = try decoder.consume(JSONSerialization.data(withJSONObject: failure))
                Issue.record("Expected a provider failure")
            } catch {
                let message = String(describing: error)
                #expect(message.contains("Invalid key [redacted] Please reconnect."))
                #expect(!message.contains("secret-key"))
            }
        }
    }

    private func consume(
        _ event: [String: Any], decoder: inout ToolStreamDecoder, ignoreError: Bool = false
    ) throws -> String {
        do {
            return textIn(try decoder.consume(JSONSerialization.data(withJSONObject: event)))
        } catch {
            if ignoreError { return "" }
            throw error
        }
    }
    private func textIn(_ events: [ModelEvent]) -> String {
        events.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }
}
