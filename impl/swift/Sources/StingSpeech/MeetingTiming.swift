import Foundation

public struct MeetingTiming: Codable, Sendable, Equatable {
    public var audioSeconds: Double
    public var modelLoadSeconds: Double
    public var diarizationSeconds: Double
    public var transcriptionSeconds: Double
    public var wallSeconds: Double
    public var updates: Int
    public var live: Bool
    public init(audioSeconds: Double = 0, modelLoadSeconds: Double = 0,
                diarizationSeconds: Double = 0, transcriptionSeconds: Double = 0,
                wallSeconds: Double = 0, updates: Int = 0, live: Bool = false) {
        self.audioSeconds = audioSeconds; self.modelLoadSeconds = modelLoadSeconds
        self.diarizationSeconds = diarizationSeconds; self.transcriptionSeconds = transcriptionSeconds
        self.wallSeconds = wallSeconds; self.updates = updates; self.live = live
    }
    public var processingRatio: Double? {
        audioSeconds > 0 ? (diarizationSeconds + transcriptionSeconds) / audioSeconds : nil
    }
    public var summary: String {
        String(format: "Audio %.1fs · model load %.2fs · diarization %.2fs · transcription %.2fs · elapsed %.1fs · %d updates",
               audioSeconds, modelLoadSeconds, diarizationSeconds, transcriptionSeconds, wallSeconds, updates)
        + (processingRatio.map { String(format: " · processing/audio %.2f×", $0) } ?? "")
    }
}
