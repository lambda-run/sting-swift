import Foundation
import StingProtocol

public enum ModelFailurePresentation {
    /// Older saved failures have only the provider's text. Restrict that fallback
    /// to a failed ChatGPT reply so ordinary conversation text is never rewritten.
    public static func isChatGPTUsageLimit(_ node: ResourceNode) -> Bool {
        guard node.status == .failed, case .message(.assistant, _) = node.content else {
            return false
        }
        if let failure = node.modelFailure, failure.code != nil {
            return failure.isChatGPTUsageLimit
        }
        return node.title == BuiltinProvider.chatGPTPlan.rawValue
            && (node.output.contains(ModelRequestFailure.chatGPTUsageLimitCode)
                || node.output.contains(
                    "The ChatGPT user has reached their Subscription Sharing usage limit."))
    }
    public static func output(for node: ResourceNode) -> String {
        guard isChatGPTUsageLimit(node) else {
            return node.output.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return
            "ChatGPT sharing limit reached. Your message is saved. [Manage ChatGPT usage](\(ModelRequestFailure.chatGPTUsageURL))."
    }
}
