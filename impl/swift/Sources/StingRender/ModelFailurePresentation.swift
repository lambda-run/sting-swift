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
        let output = node.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if node.status == .failed, let reply = node.modelFailure?.rejectedToolReply {
            // The rejected reply can itself contain fenced Markdown.
            let longest = reply.components(separatedBy: .newlines).map {
                $0.drop(while: { $0.isWhitespace }).prefix(while: { $0 == "~" }).count
            }.max() ?? 0
            let fence = String(repeating: "~", count: max(3, longest + 1))
            return output + "\n\nModel reply received by Sting\n\n" + fence + "text\n" + reply + "\n" + fence
        }
        guard isChatGPTUsageLimit(node) else { return output }
        return
            "ChatGPT sharing limit reached. Your message is saved. [Manage ChatGPT usage](\(ModelRequestFailure.chatGPTUsageURL))."
    }
}
