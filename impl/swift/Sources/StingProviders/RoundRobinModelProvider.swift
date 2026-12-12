import Foundation
import StingProtocol

/// Claims one account per request. Never retries a partially delivered stream.
public actor RoundRobinModelProvider: ModelProvider {
    private var providers: [any ModelProvider]
    private var cursor = 0
    private var routing: ConnectionRouting
    private var failures: [String: (count: Int, retryAt: ContinuousClock.Instant)] = [:]
    private static let retryDelay = Duration.seconds(30)
    private var rates: [String: Double] = [:]
    private var accountIDs: [String?]
    public init(
        _ providers: [any ModelProvider], accountIDs: [String?] = [],
        routing: ConnectionRouting = .roundRobin
    ) {
        self.providers = providers
        self.accountIDs = accountIDs
        self.routing = routing
    }
    public func update(
        _ providers: [any ModelProvider], accountIDs: [String?] = [],
        routing: ConnectionRouting = .roundRobin
    ) {
        // A new preferred account/model gets the first attempt. Token refreshes retain history.
        if let preferred = accountIDs.first ?? nil,
            preferred != (self.accountIDs.first ?? nil) || providers.first?.modelID != self.providers.first?.modelID {
            failures.removeValue(forKey: preferred)
            cursor = 0
        }
        self.providers = providers
        self.accountIDs = accountIDs
        self.routing = routing
    }
    public var supportsTools: Bool {
        get async {
            for provider in providers where await provider.supportsTools { return true }
            return false
        }
    }
    private func candidates() throws -> [(any ModelProvider, String?)] {
        guard !providers.isEmpty else {
            throw WorkspaceError.enabledModelAccountRequired
        }
        var indices = Array(providers.indices)
        if routing == .roundRobin {
            let start = cursor % providers.count
            cursor = start + 1
            indices = Array(indices[start...]) + Array(indices[..<start])
        } else if routing == .auto {
            let now = ContinuousClock.now
            failures = failures.filter { $0.value.retryAt > now }
            indices.sort { a, b in
                let left = identity(a), right = identity(b)
                let lf = failures[left]?.count ?? 0, rf = failures[right]?.count ?? 0
                if lf != rf { return lf < rf }
                // Retain the preferred first account while it remains healthy.
                if a == 0 || b == 0 { return a < b }
                let lr = rates[left, default: 0], rr = rates[right, default: 0]
                return lr == rr ? a < b : lr > rr
            }
        }
        return indices.map {
            (providers[$0], accountIDs.indices.contains($0) ? accountIDs[$0] : nil)
        }
    }
    private func identity(_ index: Int) -> String {
        (accountIDs.indices.contains(index) ? accountIDs[index] : nil) ?? String(index)
    }
    private func record(_ id: String?, failed: Bool, output: Int?, seconds: Double) {
        guard let id else { return }
        if failed {
            failures[id] = ((failures[id]?.count ?? 0) + 1, .now.advanced(by: Self.retryDelay))
        } else {
            failures.removeValue(forKey: id)
            if let output, seconds > 0 { rates[id] = Double(output) / seconds }
        }
    }
    public nonisolated func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error>
    { stream(ModelRequest(messages: messages)) }
    public nonisolated func stream(_ request: ModelRequest) -> AsyncThrowingStream<
        ModelEvent, Error
    > {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try Task.checkCancellation()
                    let candidates = try await candidates()
                    for (index, candidate) in candidates.enumerated() {
                        let (provider, accountID) = candidate
                        let requestID = UUID().uuidString, start = ContinuousClock.now
                        var input: Int?, output: Int?, decodeRate: Double?, delivered = false
                        func elapsed() -> Double {
                            let duration = start.duration(to: .now).components
                            return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
                        }
                        func report(failed: Bool = false) {
                            guard let accountID else { return }
                            continuation.yield(
                                .connectionUsage(
                                    .init(
                                        requestID: requestID, accountID: accountID,
                                        inputTokens: input,
                                        outputTokens: output, seconds: elapsed(), failed: failed,
                                        modelID: provider.modelID, decodeRate: decodeRate)))
                        }
                        report()
                        do {
                            for try await event in provider.stream(request) {
                                try Task.checkCancellation()
                                switch event {
                                case .usage(let i, let o):
                                    input = max(input ?? 0, max(0, i))
                                    output = max(output ?? 0, max(0, o))
                                    report()
                                case .text(let text), .thinkingSummary(let text): delivered = delivered || !text.isEmpty
                                case .thinkingSummaryEnded: break
                                case .toolCall, .providerItems: delivered = true
                                case .decodeRate(let rate): decodeRate = rate
                                case .connectionUsage, .localModelPrompt, .agentRoundPrompt: break
                                }
                                continuation.yield(event)
                            }
                            try Task.checkCancellation()
                            await record(
                                accountID, failed: false, output: output, seconds: elapsed())
                            report()
                            continuation.finish()
                            return
                        } catch {
                            guard !Task.isCancelled, !(error is CancellationError) else { throw error }
                            report(failed: true)
                            await record(
                                accountID, failed: true, output: output, seconds: elapsed())
                            // Never replay a stream after text, tool calls, or continuation items.
                            if delivered || index == candidates.count - 1 {
                                throw error
                            }
                        }
                    }
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }
}
