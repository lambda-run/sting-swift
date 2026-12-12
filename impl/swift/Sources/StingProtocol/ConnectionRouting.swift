import Foundation

public enum ConnectionRouting: String, Codable, CaseIterable, Sendable {
    case auto, roundRobin, priority

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .roundRobin: "Round robin"
        case .priority: "Priority"
        }
    }
    public var detail: String {
        switch self {
        case .auto: "Prefer your default, then choose by availability, recent failures and speed."
        case .roundRobin: "Rotate enabled accounts within each provider."
        case .priority: "Drag to set fallback order. Skip unavailable accounts."
        }
    }
}

public enum ConnectionRole: String, Codable, CaseIterable, Sendable {
    case general, vision, decision
    public var title: String {
        switch self {
        case .general: "Default model"
        case .vision: "Vision"
        case .decision: "Decisions"
        }
    }
    public var routingID: String { "sting.default." + rawValue }
}

/// Persist only account identity and model, never a second copy of credentials.
public struct ConnectionSelection: Codable, Equatable, Sendable {
    public var accountID: String
    public var model: String
    public init(accountID: String, model: String) {
        self.accountID = accountID
        self.model = model
    }
}
