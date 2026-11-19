import Foundation
import StingProtocol

public struct ConnectionUsageSummary: Sendable {
    public var tokens: Int?
    public var requests = 0
    public var failures = 0
    public var measuredSeconds = 0.0
    public var lastRequestFailed = false
    private var measuredTokens = 0
    private var measuredOutputTokens = 0
    public var outputRate: Double? {
        measuredSeconds > 0 ? Double(measuredOutputTokens) / measuredSeconds : nil
    }
    public var outputRateLabel: String {
        outputRate.map { String(format: "%.1f output tok/s", $0) } ?? "Not measured"
    }
    public var burnRate: Double? {
        guard measuredSeconds > 0 else { return nil }
        return Double(measuredTokens) / measuredSeconds
    }
    public init() {}
    mutating func include(_ usage: ConnectionUsage) {
        lastRequestFailed = usage.failed
        requests += 1
        if usage.failed { failures += 1 }
        guard let input = usage.inputTokens, let output = usage.outputTokens, input >= 0,
            output >= 0
        else { return }
        let sum = input.addingReportingOverflow(output)
        let value = sum.overflow ? Int.max : sum.partialValue
        tokens = (tokens ?? 0) + min(Int.max - (tokens ?? 0), value)
        if usage.seconds.isFinite, usage.seconds > 0 {
            measuredSeconds += usage.seconds
            measuredTokens += min(Int.max - measuredTokens, value)
            measuredOutputTokens += min(Int.max - measuredOutputTokens, output)
        }
    }
    public var tokenLabel: String { tokens.map { MetricFormatting.count($0) + " tok" } ?? "— tok" }
    public var rateLabel: String { burnRate.map { String(format: "%.1f tok/s", $0) } ?? "— tok/s" }
}

/// Account bars compare recorded usage, not a provider's quota or remaining balance.
public struct ConnectionUsageOverview: Sendable {
    public var accounts: [String: ConnectionUsageSummary] = [:]
    public var total = ConnectionUsageSummary()
    public var maximumAccountBurnRate: Double { accounts.values.compactMap(\.burnRate).max() ?? 0 }
    public var maximumAccountTokens: Int { accounts.values.compactMap(\.tokens).max() ?? 0 }
    public init(snapshot: WorkspaceSnapshot) {
        var seen = Set<String>(), legacyTokens = 0, hasLegacy = false
        for node in snapshot.nodes.sorted(by: { $0.updatedAt < $1.updatedAt }) where !node.isDemo {
            guard case .message(.assistant, _) = node.content, node.actionCall == nil else {
                continue
            }
            let records = node.connectionUsage ?? []
            if records.isEmpty, let tokens = node.metrics.tokens, tokens >= 0 {
                legacyTokens += min(Int.max - legacyTokens, tokens)
                hasLegacy = true
            }
            for usage in records where seen.insert(usage.requestID).inserted {
                accounts[usage.accountID, default: ConnectionUsageSummary()].include(usage)
                total.include(usage)
            }
        }
        if hasLegacy {
            total.tokens = (total.tokens ?? 0) + min(Int.max - (total.tokens ?? 0), legacyTokens)
        }
    }
}
