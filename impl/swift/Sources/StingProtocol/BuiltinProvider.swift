/// Reserved provider identities. Configured providers may use arbitrary names.
/// Raw values keep existing connection files and daemon requests compatible.
public enum BuiltinProvider: String, Sendable {
    case unconfigured = "demo"
    case chatGPTPlan = "ChatGPT plan"
}
