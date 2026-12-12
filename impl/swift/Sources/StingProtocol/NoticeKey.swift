import Foundation

/// Deduplication identity, distinct from the notice's row ID or display text.
public struct NoticeKey: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.init(rawValue: value) }
    private static let approvalPrefix = "approval:"
    public static func approval(_ requestID: String) -> Self {
        .init(rawValue: approvalPrefix + requestID)
    }
    public static func localApproval() -> Self {
        .init(rawValue: "local-approval:" + UUID().uuidString)
    }
    public static func operation(_ id: String, status: NodeStatus) -> Self {
        .init(rawValue: "operation:\(id):\(status.rawValue)")
    }
    public static func error(_ message: String) -> Self { .init(rawValue: "error:" + message) }
    public static func unique() -> Self { .init(rawValue: UUID().uuidString) }
    public var isHostApproval: Bool { rawValue.hasPrefix(Self.approvalPrefix) }
    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }
    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(rawValue)
    }
}
