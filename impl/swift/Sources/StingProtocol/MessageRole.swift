/// Roles are shared by stored messages, conversation exports and model requests.
/// Raw values preserve the existing JSON representation at the provider boundary.
public enum MessageRole: String, Codable, CaseIterable, Sendable {
    case system, developer, user, assistant, tool

    public var isInstruction: Bool { self == .system || self == .developer }
    public var title: String { rawValue.capitalized }
}
