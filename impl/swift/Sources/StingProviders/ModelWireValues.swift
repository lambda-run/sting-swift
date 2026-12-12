/// ModelStreamEvent values recognized by our provider adapters.
enum ModelStreamEvent: String {
    case responseFailed = "response.failed"
    case responseIncomplete = "response.incomplete"
    case error = "error"
    case responseOutputTextDelta = "response.output_text.delta"
    case responseSummaryDelta = "response.reasoning_summary_text.delta"
    case responseSummaryDone = "response.reasoning_summary_text.done"
    case responseOutputTextDone = "response.output_text.done"
    case responseContentPartDone = "response.content_part.done"
    case responseRefusalDelta = "response.refusal.delta"
    case responseRefusalDone = "response.refusal.done"
    case responseOutputItemAdded = "response.output_item.added"
    case responseOutputItemDone = "response.output_item.done"
    case responseFunctionCallArgumentsDelta = "response.function_call_arguments.delta"
    case responseFunctionCallArgumentsDone = "response.function_call_arguments.done"
    case responseCompleted = "response.completed"
    case contentBlockStart = "content_block_start"
    case contentBlockDelta = "content_block_delta"
    case inputJsonDelta = "input_json_delta"
    case textDelta = "text_delta"
    case thinkingDelta = "thinking_delta"
    case signatureDelta = "signature_delta"
    case messageDelta = "message_delta"
    case contentBlockStop = "content_block_stop"
    case messageStop = "message_stop"
}

/// ModelItemType values recognized by our provider adapters.
enum ModelItemType: String, Codable {
    case message = "message"
    case outputText = "output_text"
    case refusal = "refusal"
    case functionCall = "function_call"
    case functionCallOutput = "function_call_output"
    case function = "function"
    case toolUse = "tool_use"
    case toolResult = "tool_result"
    case text = "text"
}

/// ModelStopReason values recognized by our provider adapters.
enum ModelStopReason: String {
    case stop = "stop"
    case toolCalls = "tool_calls"
    case endTurn = "end_turn"
    case toolUse = "tool_use"
    case stopSequence = "stop_sequence"
}

/// Terminal response states at the provider boundary.
enum ModelResponseStatus: String {
    case completed, failed, incomplete, cancelled, queued
    case inProgress = "in_progress"
}
