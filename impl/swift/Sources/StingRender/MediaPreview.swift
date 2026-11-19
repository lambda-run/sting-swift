import Foundation
import OneShotUI

public typealias MediaPreviewKind = OneShotUI.MediaPreviewKind

/// Decoder output stays separate from layout; no file or decoder work occurs on
/// the drawing path. Waveform samples are normalized peaks from the actual file.
public struct MediaPreview: Sendable {
    public var posterPath: String?
    public var aspectRatio: Double?
    public var waveform: [Double]
    public var duration: Double
    public var unavailable: Bool
    public var error: String?
    public init(
        posterPath: String? = nil, waveform: [Double] = [], duration: Double = 0,
        unavailable: Bool = false, error: String? = nil, aspectRatio: Double? = nil
    ) {
        self.posterPath = posterPath
        self.aspectRatio = aspectRatio
        self.waveform = waveform
        self.duration = duration
        self.unavailable = unavailable
        self.error = error
    }
    public static func time(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        if seconds > 0, seconds < 10 {
            return String(format: "0:%04.1f", seconds)
        }
        let total = Int(min(999_999_999, max(0, seconds)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

public enum AudioWaveform {
    public static func draw(
        samples: [Double], progress: Double, in rect: Rect, source: String,
        into list: inout DisplayList
    ) {
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else {
            return
        }
        let progress = progress.isFinite ? min(1, max(0, progress)) : 0
        let count = max(1, Int(min(2048, rect.width / 4))), step = rect.width / Double(count)
        for index in 0..<count {
            let sample =
                samples.isEmpty
                ? 0.04 : samples[min(samples.count - 1, index * samples.count / count)]
            let peak = sample.isFinite ? sample : 0
            let h = max(2, min(1, max(0, peak)) * rect.height)
            let bar = Rect(
                rect.x + Double(index) * step, rect.y + (rect.height - h) / 2, max(1, step - 2), h)
            var ink = Ink.accent
            if Double(index) / Double(count) > progress { ink.a = 0.28 }
            list.commands.append(.rounded(bar, 1, ink))
        }
        list.hits.append(.init(rect, .seekAudio, "\(min(1,max(0,progress)))\n\(source)"))
    }
}
