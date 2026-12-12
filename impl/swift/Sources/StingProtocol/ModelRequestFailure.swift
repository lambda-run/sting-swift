import Foundation

/// Non-secret diagnostics survive the daemon boundary and workspace reloads.
public struct ModelRequestFailure: Error, LocalizedError, CustomStringConvertible, Codable,
    Equatable, Sendable
{
    public static let chatGPTUsageLimitCode = "subscription_sharing_usage_limit_exceeded"
    public static let chatGPTUsageURL = "https://chatgpt.com/settings/usage"
    public let message: String
    public let code: String?
    public let parameter: String?
    public let httpStatus: Int?
    public let requestID: String?
    public let rejectedToolReply: String?

    public init(
        message: String, code: String? = nil, parameter: String? = nil,
        httpStatus: Int? = nil, requestID: String? = nil, rejectedToolReply: String? = nil
    ) {
        self.message = message
        self.code = code
        self.parameter = parameter
        self.httpStatus = httpStatus
        self.requestID = requestID
        self.rejectedToolReply = rejectedToolReply
    }
    public var isChatGPTUsageLimit: Bool { code == Self.chatGPTUsageLimitCode }
    public var isUnsupportedInferenceOption: Bool {
        guard let code, let parameter,
            [
                "subscription_sharing_unsupported_capability", "unsupported_value", "invalid_value",
                "unsupported_parameter",
            ].contains(code)
        else { return false }
        return ["reasoning", "reasoning.effort", "reasoning_effort", "service_tier"].contains(
            parameter)
    }
    public var errorDescription: String? {
        if rejectedToolReply != nil { return message }
        if isChatGPTUsageLimit {
            return
                "ChatGPT plan usage limit reached. Review the plan or Sting’s limit in ChatGPT usage settings."
        }
        if isUnsupportedInferenceOption {
            let control = parameter == "service_tier" ? "Speed" : "Thinking"
            return
                "The model rejected the \(control) option. Set \(control) to Auto in the model controls, then retry."
        }
        let status = httpStatus.map { " (HTTP \($0))" } ?? ""
        return "Model request failed\(status): \(message)"
    }
    public var description: String { errorDescription ?? message }
}
