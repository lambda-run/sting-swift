/// Identifies opaque provider continuation data without coupling the protocol to an adapter.
public enum ProviderFormat: String, Codable, CaseIterable, Sendable {
    case openAI, anthropic, responses, chatJimmy
}

/// The routing key is also stored in existing agents, accounts and message history.
public enum LocalModel {
    public static let route = "ChatJimmy"
    public static let title = "LocalModel"
    public static func providerTitle(_ routeID: String) -> String {
        routeID == route ? title : routeID
    }
}
