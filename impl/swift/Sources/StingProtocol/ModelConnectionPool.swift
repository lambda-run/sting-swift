import Foundation

/// Ephemeral credentials carried only over the private host/daemon channel.
public struct ModelConnectionCredential: Codable, Sendable {
    public var accountID: String?
    public var baseURL: String
    public var model: String
    public var style: ProviderFormat
    public var key: String
    public var authentication: ModelAuthentication
    public var routing: ConnectionRouting?
    public init(
        baseURL: String, model: String, style: ProviderFormat, key: String,
        authentication: ModelAuthentication = .apiKey, accountID: String? = nil,
        routing: ConnectionRouting? = nil
    ) {
        self.accountID = accountID
        self.baseURL = baseURL
        self.model = model
        self.style = style
        self.key = key
        self.authentication = authentication
        self.routing = routing
    }
}
