import Foundation
import StingProtocol

/// Claims one account per request. Never retries a partially delivered stream.
public actor RoundRobinModelProvider: ModelProvider {
    private var providers: [any ModelProvider]
    private var cursor = 0
    private var routing: ConnectionRouting
    private var failures: [String: Int] = [:]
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
        self.providers = providers
        self.accountIDs = accountIDs
        self.routing = routing
    }
    public nonisolated var supportsTools: Bool { true }
    private func candidates() throws -> [(any ModelProvider, String?)] {
        guard !providers.isEmpty else {
            throw WorkspaceError.invalid("Enable an account in Connections before sending.")
        }
        var indices = Array(providers.indices)
        if routing == .roundRobin {
            let start = cursor % providers.count
            cursor = start + 1
            indices = Array(indices[start...]) + Array(indices[..<start])
        } else if routing == .auto {
            indices.sort { a, b in
                let left = identity(a), right = identity(b)
                let lf = failures[left, default: 0], rf = failures[right, default: 0]
                if lf != rf { return lf < rf }
                // Retain the preferred first account while it remains healthy.
                if a == 0 || b == 0 { return a == 0 }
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
        failures[id] = failed ? failures[id, default: 0] + 1 : 0
        if !failed, let output, seconds > 0 { rates[id] = Double(output) / seconds }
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
                        var input: Int?, output: Int?, delivered = false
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
                                        modelID: provider.modelID)))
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
                                case .text(let text): delivered = delivered || !text.isEmpty
                                case .toolCall, .providerItems: delivered = true
                                case .connectionUsage: break
                                }
                                continuation.yield(event)
                            }
                            await record(
                                accountID, failed: false, output: output, seconds: elapsed())
                            report()
                            continuation.finish()
                            return
                        } catch {
                            report(failed: true)
                            await record(
                                accountID, failed: true, output: output, seconds: elapsed())
                            // Never replay a stream after text, tool calls, or continuation items.
                            if delivered || Task.isCancelled || index == candidates.count - 1 {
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
