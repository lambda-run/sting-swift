/// Open-ended machine address with a typed local-machine identity.
/// Encodes as a string for compatibility with saved workspaces.
public struct MachineAddress: RawRepresentable, Hashable, Codable, Sendable,
    ExpressibleByStringLiteral
{
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.init(rawValue: value) }
    public static let local = Self(rawValue: "localhost")
    public var isLocal: Bool { self == .local }
    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }
    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(rawValue)
    }
}
