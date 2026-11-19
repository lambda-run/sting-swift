import Foundation
import OneShotUI
import StingProtocol

/// Recorded usage in the active chat (or workspace), never an account balance estimate.
public struct ModelUsageSummary: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case unknown, responding, replied, limitReported, failed
    }
    public let provider: String
    public let model: String?
    public let selectedModel: String?
    public let fallbackFrom: String?
    public let isChatScoped: Bool
    public let tokens: Int?
    public let status: Status
    public let burnRate: Double?
    public let outputRate: Double?
    public var usesChatGPTPlan: Bool { provider == BuiltinProvider.chatGPTPlan.rawValue }
    public init(provider: String, snapshot: WorkspaceSnapshot, model: String? = nil,
        resourceID: String? = nil, index suppliedIndex: WorkspaceIndex? = nil) {
        self.provider = provider
        let index = suppliedIndex ?? (resourceID == nil ? nil : WorkspaceIndex(snapshot))
        let root = resourceID.flatMap { id in
            index.flatMap { SessionIdentity.root(for: id, snapshot: snapshot, index: $0) }
        }
        isChatScoped = root != nil
        var total = 0, reported = false
        var latest: ResourceNode?
        var measuredTokens = 0.0, measuredSeconds = 0.0, measuredOutput = 0.0
        var measuredRequests = Set<String>()
        for node in snapshot.nodes {
            guard case .message(.assistant, _) = node.content, node.actionCall == nil,
                (node.modelProviderID ?? node.title) == provider
            else { continue }
            if let root, let index,
                SessionIdentity.root(for: node.id, snapshot: snapshot, index: index) != root { continue }
            if let value = node.metrics.tokens, value >= 0 {
                total += min(Int.max - total, value)
                reported = true
            }
            for usage in node.connectionUsage ?? []
            where measuredRequests.insert(usage.requestID).inserted {
                if let output = usage.outputTokens, output >= 0,
                    usage.seconds.isFinite, usage.seconds > 0
                {
                    measuredTokens += Double(max(0, usage.inputTokens ?? 0)) + Double(output)
                    measuredOutput += Double(output)
                    measuredSeconds += usage.seconds
                }
            }
            if latest == nil || node.updatedAt >= latest!.updatedAt { latest = node }
        }
        tokens = reported ? total : nil
        burnRate = measuredSeconds > 0 ? measuredTokens / measuredSeconds : nil
        outputRate = measuredSeconds > 0 ? measuredOutput / measuredSeconds : nil
        let recordedModel = (latest?.connectionUsage ?? []).reversed()
            .compactMap(\.modelID).first(where: { !$0.isEmpty }) ?? latest?.modelID
        let configured = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        selectedModel = configured?.isEmpty == false ? configured : nil
        self.model = latest?.status == .running && recordedModel?.isEmpty == false
            ? recordedModel
            : (selectedModel?.isEmpty == false ? selectedModel : recordedModel)
        fallbackFrom = latest?.status == .running
            ? latest?.connectionUsage?.last(where: {
                $0.failed && $0.modelID?.isEmpty == false && $0.modelID != recordedModel
            })?.modelID : nil
        if let latest {
            if ModelFailurePresentation.isChatGPTUsageLimit(latest) {
                status = .limitReported
            } else {
                switch latest.status {
                case .running: status = .responding
                case .complete: status = .replied
                case .failed, .offline: status = .failed
                case .idle, .cancelled: status = .unknown
                }
            }
        } else {
            status = .unknown
        }
    }
    public var statusLabel: String {
        switch status {
        case .unknown: "Usage"
        case .responding: "Responding"
        case .replied: "Last reply OK"
        case .limitReported: "Limit reported"
        case .failed: "Last request failed"
        }
    }
    public var label: String {
        "\(modelLabel) · \(statusLabel) · \(tokens.map(MetricFormatting.count) ?? "—") tok used"
            + (outputRate.map { String(format: " · %.1f avg output tok/s", $0) } ?? "")
    }
    public var displayName: String {
        model ?? (usesChatGPTPlan ? "ChatGPT" : (provider.hasPrefix("sting.default.") ? "No model selected" : provider))
    }
    private var modelLabel: String { displayName + (fallbackFrom == nil ? "" : " (fallback)") }
    public func footerLabel(width: Double) -> String {
        let name = modelLabel
        let count = tokens.map { MetricFormatting.count($0) + " tok" } ?? "— tok"
        let rate = outputRate.map { String(format: "%.1f avg output tok/s", $0) }
        let candidates = [label, ([name, count] + (rate.map { [$0] } ?? [])).joined(separator: " · "),
            ([name] + (rate.map { [$0] } ?? [])).joined(separator: " · "),
            [name, count].joined(separator: " · "), name]
        return candidates.first { UIBadge.width($0, size: .small, dot: true) <= width } ?? name
    }
    public var accessibilityLabel: String {
        let scope = isChatScoped ? "this chat" : "this workspace"
        let recorded = tokens.map { "\($0) tokens recorded in \(scope)" }
            ?? "Token usage has not been reported in \(scope)"
        let action =
            usesChatGPTPlan
            ? "Open ChatGPT usage for remaining allowance and reset time" : "Open model connections"
        return "\(displayName). Connection: \(provider). \(statusLabel). \(recorded)."
            + (fallbackFrom.map { " Fallback from \($0) after a failed request." } ?? "")
            + (selectedModel.map { " Selected model: \($0)." } ?? "")
            + (burnRate.map {
                String(
                    format: " Average token burn %.1f tokens per second of active request time.", $0
                )
            } ?? "")
            + (outputRate.map { String(format: " Average output rate %.1f tokens per second, including reasoning tokens when the provider reports them, over recorded request time. Not a live rate.", $0) } ?? "")
            + " \(action)."
    }
}
