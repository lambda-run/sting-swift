/// Identifies opaque provider continuation data without coupling the protocol to an adapter.
public enum ProviderFormat: String, Codable, CaseIterable, Sendable {
    case openAI, anthropic, responses
}
