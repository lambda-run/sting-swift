import Foundation

/// One provider request, updated in place as usage arrives. Contains no credentials.
public struct ConnectionUsage: Codable, Equatable, Sendable {
    public var requestID: String
    public var accountID: String
    public var modelID: String?
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var seconds: Double
    /// Output tokens per second during generation, as reported by the provider.
    public var decodeRate: Double?
    public var failed: Bool
    public init(
        requestID: String, accountID: String, inputTokens: Int? = nil, outputTokens: Int? = nil,
        seconds: Double, failed: Bool = false, modelID: String? = nil, decodeRate: Double? = nil
    ) {
        self.requestID = requestID
        self.accountID = accountID
        self.modelID = modelID
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.seconds = seconds
        self.failed = failed
        self.decodeRate = decodeRate
    }
}
