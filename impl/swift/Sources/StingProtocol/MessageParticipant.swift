import Foundation

/// Message attribution is independent of model roles. Meetings use the same
/// message renderer as AI chats, with a named participant and recording range.
public struct MessageParticipant: Codable, Equatable, Sendable {
    public var id: Int
    public var name: String
    public var isSuggested: Bool
    public var start: Double
    public var end: Double
    public init(id: Int, name: String, isSuggested: Bool = false, start: Double, end: Double) {
        self.id = id; self.name = name; self.isSuggested = isSuggested
        self.start = start; self.end = end
    }
    public var label: String {
        name + (isSuggested ? "?" : "") + " · " + Self.time(start) + "–" + Self.time(end)
    }
    private static func time(_ value: Double) -> String {
        let tenths = Int((max(0, min(1_000_000, value.isFinite ? value : 0)) * 10).rounded())
        return String(format: "%02d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
}

/// Marks generated meeting resources so updates never overwrite ordinary chat
/// messages or tool output. The JSON remains the editable source of truth.
public struct MeetingSource: Codable, Equatable, Sendable {
    public var id: String
    public var historyPath: String?
    public var audioStart: Double?
    public init(id: String, historyPath: String? = nil, audioStart: Double? = nil) {
        self.id = id
        self.historyPath = historyPath
        self.audioStart = audioStart
    }
}
