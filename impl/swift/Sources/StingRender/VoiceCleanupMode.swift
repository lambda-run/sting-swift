import Foundation

/// Output length approximates work completed; generation can shorten or expand
/// the source. Only successful completion may fill the remaining five percent.
public enum VoiceCleanupProgress {
    public static func estimate(original: String, partial: String) -> Double {
        min(0.95, Double(partial.utf16.count) / Double(max(1, original.utf16.count)))
    }
}

/// A deliberately approximate display value: modest movement while waiting
/// for the first token, then smoothly follow the output-length estimate.
public struct VoiceCleanupAnimation: Sendable {
    private var began: Double?
    private var previousTime: Double?
    private var displayed = 0.0
    private var target = 0.0
    public init() {}
    public mutating func reset() { self = Self() }
    public mutating func value(progress: Double, at time: Double, reduceMotion: Bool = false)
        -> Double
    {
        guard time.isFinite else { return displayed }
        if began == nil { began = time }
        let elapsed = max(0, time - (began ?? time))
        let waitingEstimate = 0.02 + 0.10 * (1 - exp(-elapsed / 2))
        let reported = progress.isFinite ? max(0, min(1, progress)) : 0
        target = max(target, min(0.95, max(reported, waitingEstimate)))
        if reported >= 1 {
            displayed = 1
        } else if reduceMotion {
            displayed = target
        } else {
            let delta = max(0, time - (previousTime ?? time))
            displayed += (target - displayed) * (1 - exp(-delta / 0.12))
        }
        previousTime = max(previousTime ?? time, time)
        return max(0, min(1, displayed))
    }
}

public enum VoiceCleanupMode: String, Codable, Sendable, CaseIterable {
    case off, fast, ultrafast
    public static let minimumWords = 150
    public func shouldClean(_ text: String) -> Bool {
        self != .off && text.split(whereSeparator: \.isWhitespace).count >= Self.minimumWords
    }
    public var title: String {
        switch self {
        case .off: "Off · original transcription"
        case .fast: "Clean up · Luna Fast"
        case .ultrafast: "Clean up · Sol Ultrafast"
        }
    }
    public var detail: String {
        switch self {
        case .off: "Keep transcription local."
        case .fast: "Clean up dictations of 150 words or more. Shorter dictations skip AI cleanup."
        case .ultrafast:
            "Clean up dictations of 150 words or more with Sol Ultrafast. Higher usage cost; account availability applies."
        }
    }
}
