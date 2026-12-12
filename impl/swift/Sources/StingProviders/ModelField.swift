/// Stable ModelField names used only at the JSON boundary. Unknown fields remain preservable.
public enum ModelField: String, CodingKey, CaseIterable, Sendable {
    case code, detail, param, reason
    case incompleteDetails = "incomplete_details"
    case requestId = "request_id"
    case arguments
    case callId = "call_id"
    case choices
    case completionTokens = "completion_tokens"
    case content
    case contentBlock = "content_block"
    case contentIndex = "content_index"
    case created
    case createdAt = "created_at"
    case data
    case delta
    case description
    case effort
    case error
    case extraContent = "extra_content"
    case finishReason = "finish_reason"
    case function
    case id
    case include
    case includeUsage = "include_usage"
    case index
    case input
    case mcpInputSchema = "inputSchema"
    case inputSchema = "input_schema"
    case inputTokens = "input_tokens"
    case isError = "is_error"
    case item
    case maxTokens = "max_tokens"
    case message
    case messages
    case model
    case models
    case name
    case output
    case outputIndex = "output_index"
    case outputTokens = "output_tokens"
    case parameters
    case part
    case partialJson = "partial_json"
    case promptTokens = "prompt_tokens"
    case reasoning
    case reasoningContent = "reasoning_content"
    case summary
    case reasoningEffort = "reasoning_effort"
    case releaseDate = "release_date"
    case releasedAt = "released_at"
    case response
    case refusal
    case role
    case serviceTier = "service_tier"
    case signature
    case slug
    case status
    case stopReason = "stop_reason"
    case store
    case stream
    case streamOptions = "stream_options"
    case strict
    case supportedReasoningLevels = "supported_reasoning_levels"
    case supportedServiceTiers = "supported_service_tiers"
    case system
    case text
    case thinking
    case thoughtSignature = "thought_signature"
    case toolCallId = "tool_call_id"
    case toolCalls = "tool_calls"
    case toolUseId = "tool_use_id"
    case tools
    case type
    case usage
    case visibility
}
