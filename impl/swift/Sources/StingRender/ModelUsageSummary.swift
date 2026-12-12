import Foundation
import OneShotUI
import StingProtocol

/// Combine provider decode samples using the generation time represented by each rate.
struct ProviderDecodeSpeed {
    private var tokens = 0.0
    private var seconds = 0.0
    private var complete = true

    mutating func include(_ usage: ConnectionUsage) {
        guard let count = usage.outputTokens, count >= 0 else {
            if !usage.failed { complete = false }
            return
        }
        guard count > 0 else { return }
        guard let rate = usage.decodeRate, rate.isFinite, rate > 0 else {
            complete = false
            return
        }
        tokens += Double(count)
        seconds += Double(count) / rate
    }

    var rate: Double? {
        guard complete, seconds.isFinite, seconds > 0 else { return nil }
        let result = tokens / seconds
        return result.isFinite ? result : nil
    }
}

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
    public let decodeRate: Double?
    public var usesChatGPTPlan: Bool { provider == BuiltinProvider.chatGPTPlan.rawValue }
    public init(provider: String, snapshot: WorkspaceSnapshot, model: String? = nil,
        resourceID: String? = nil, index suppliedIndex: WorkspaceIndex? = nil,
        localAccounts: Set<String> = [], selectedLocalModel: Bool = false) {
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
        var decode = ProviderDecodeSpeed()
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
                decode.include(usage)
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
        decodeRate = decode.rate
        outputRate = measuredSeconds > 0 ? measuredOutput / measuredSeconds : nil
        let attempts = latest?.connectionUsage ?? []
        func displayModel(_ attempt: ConnectionUsage) -> String? {
            localAccounts.contains(attempt.accountID) ? LocalModel.title : attempt.modelID
        }
        let recordedModel = attempts.reversed().compactMap(displayModel).first(where: { !$0.isEmpty })
            ?? latest?.modelID
        let configured = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        selectedModel = selectedLocalModel ? LocalModel.title : (configured?.isEmpty == false ? configured : nil)
        self.model = latest?.status == .running ? recordedModel ?? selectedModel : selectedModel ?? recordedModel
        fallbackFrom = latest?.status == .running ? attempts.reversed().filter(\.failed)
            .compactMap(displayModel).first(where: { !$0.isEmpty && $0 != recordedModel }) : nil
        if latest?.status != .running, provider != LocalModel.route,
            let selectedModel, let recordedModel, selectedModel != recordedModel {
            status = .unknown
        } else if let latest {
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
    private var averageRateLabel: String? {
        if let decodeRate { return String(format: "%.0f avg output tok/s generating", decodeRate) }
        return outputRate.map { String(format: "%.1f avg output tok/s per request", $0) }
    }
    public var label: String {
        "\(modelLabel) · \(statusLabel) · \(tokens.map(MetricFormatting.count) ?? "—") tok used"
            + (averageRateLabel.map { " · " + $0 } ?? "")
    }
    public var displayName: String {
        if provider == LocalModel.route { return LocalModel.title }
        return model ?? (usesChatGPTPlan ? "ChatGPT" : (provider.hasPrefix("sting.default.") ? "No model selected" : provider))
    }
    private var modelLabel: String { displayName + (fallbackFrom == nil ? "" : " (fallback)") }
    public func footerLabel(width: Double) -> String {
        let name = modelLabel
        let count = tokens.map { MetricFormatting.count($0) + " tok" } ?? "— tok"
        let rate = averageRateLabel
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
        return "\(displayName). Connection: \(LocalModel.providerTitle(provider)). \(statusLabel). \(recorded)."
            + (fallbackFrom.map { " Fallback from \($0) after a failed request." } ?? "")
            + (provider == LocalModel.route ? "" : selectedModel.map { " Selected model: \($0)." } ?? "")
            + (burnRate.map {
                String(
                    format: " Average token burn %.1f tokens per second of active request time.", $0
                )
            } ?? "")
            + (decodeRate.map { String(format: " Average provider decode speed %.0f output tokens per second of generation.", $0) } ?? "")
            + (outputRate.map { String(format: " Average output rate %.1f tokens per second, including reasoning tokens when the provider reports them, over recorded request time. Not a live rate.", $0) } ?? "")
            + " \(action)."
    }
}
