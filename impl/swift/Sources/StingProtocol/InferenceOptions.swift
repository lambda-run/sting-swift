import Foundation

/// Portable request preferences; adapters translate these, never the UI.
public struct InferenceOptions: Codable, Equatable, Sendable {
    public var effort: ReasoningEffort?
    public var speed: InferenceSpeed?
    public init(effort: ReasoningEffort? = nil, speed: InferenceSpeed? = nil) {
        self.effort = effort
        self.speed = speed
    }
    private enum CodingKeys: String, CodingKey, CaseIterable { case effort, speed }
    public init(from decoder: Decoder) throws {
        try SettingsDecoding.rejectUnknownKeys(in: decoder, allowing: CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        effort = try values.decodeIfPresent(ReasoningEffort.self, forKey: .effort)
        speed = try values.decodeIfPresent(InferenceSpeed.self, forKey: .speed)
    }
}
public enum ReasoningEffort: String, Codable, CaseIterable, Sendable {
    case none, minimal, low, medium, high, xhigh, max
    public var title: String {
        switch self {
        case .xhigh: "Extra high"
        default: rawValue.capitalized
        }
    }
}
public enum InferenceSpeed: String, Codable, CaseIterable, Sendable {
    case standard, fast, ultrafast
    public var title: String { rawValue.capitalized }
}
