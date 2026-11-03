/// ModelStreamEvent values recognized by our provider adapters.
enum ModelStreamEvent:String {
    case responseFailed = "response.failed"
    case responseIncomplete = "response.incomplete"
    case error = "error"
    case responseOutputTextDelta = "response.output_text.delta"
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
enum ModelItemType:String {
    case functionCall = "function_call"
    case functionCallOutput = "function_call_output"
    case function = "function"
    case toolUse = "tool_use"
    case toolResult = "tool_result"
    case text = "text"
}

/// ModelStopReason values recognized by our provider adapters.
enum ModelStopReason:String {
    case stop = "stop"
    case toolCalls = "tool_calls"
    case endTurn = "end_turn"
    case toolUse = "tool_use"
    case stopSequence = "stop_sequence"
}
