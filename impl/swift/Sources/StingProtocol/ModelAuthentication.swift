/// How a manually supplied provider credential is sent. OIDC subject tokens
/// must first be exchanged for a provider access token outside this transport.
public enum ModelAuthentication: String, Codable, CaseIterable, Sendable {
    case apiKey, bearerToken
    public var title: String { self == .apiKey ? "API key" : "Bearer token" }
}
