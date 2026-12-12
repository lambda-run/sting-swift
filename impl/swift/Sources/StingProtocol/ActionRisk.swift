import Foundation

public enum ActionRiskLevel: String, Codable, CaseIterable, Sendable {
    case l1 = "L1"
    case l2 = "L2"
    case l3 = "L3"

    public var detail: String {
        switch self {
        case .l1: "Read-only inspection with no sensitive data disclosure or side effects."
        case .l2:
            "Reversible local workspace work, edits or development commands with bounded impact."
        case .l3:
            "Production or remote mutation, deletion, deployment, money, external communication, secrets, security changes, or uncertain impact. Requires human approval."
        }
    }
}

public struct ActionRiskDecision: Codable, Equatable, Sendable {
    public var level: ActionRiskLevel
    public var confidence: Double
    public var reason: String
    public var classifier: String

    public init(level: ActionRiskLevel, confidence: Double, reason: String, classifier: String) {
        self.level = level
        self.confidence = confidence
        self.reason = reason
        self.classifier = classifier
    }

    public var allowsAutomaticApproval: Bool {
        level != .l3 && confidence.isFinite && (0.95...1).contains(confidence)
    }

    public static func review(_ reason: String) -> Self {
        Self(level: .l3, confidence: 0, reason: reason, classifier: "policy")
    }
}
