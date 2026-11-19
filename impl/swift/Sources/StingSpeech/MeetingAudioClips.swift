import AVFoundation
import Foundation

public struct MeetingAudioClip: Sendable {
    public let index: Int
    public let url: URL
    public init(index: Int, url: URL) { self.index = index; self.url = url }
}

/// Split only by the diarizer's recording offsets. Overlapping turns retain
/// the original mixed audio; this does not synthesize isolated voices.
public enum MeetingAudioClips {
    public static func export(audio: URL, segments: [SpeakerSegment], directory: URL) throws
        -> [MeetingAudioClip]
    {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let input = try AVAudioFile(forReading: audio, commonFormat: .pcmFormatFloat32,
                                    interleaved: false)
        let rate = input.processingFormat.sampleRate
        guard rate.isFinite, rate > 0 else { throw SpeechError.invalidAudio }
        return try segments.enumerated().map { index, segment in
            guard segment.start.isFinite, segment.end.isFinite, segment.start >= 0,
                  segment.end > segment.start, segment.end <= Double(input.length) / rate + 0.1 else {
                throw SpeechError.invalidAudio
            }
            let start = AVAudioFramePosition((segment.start * rate).rounded())
            let end = min(input.length, AVAudioFramePosition((segment.end * rate).rounded()))
            guard start >= 0, end > start else { throw SpeechError.invalidAudio }
            let filename = "turn-\(index)-\(start)-\(end).caf"
            let output = directory.appendingPathComponent(filename)
            if fm.fileExists(atPath: output.path) { return MeetingAudioClip(index: index, url: output) }
            let staging = directory.appendingPathComponent(".\(UUID().uuidString).caf")
            do {
                var writer: AVAudioFile? = try AVAudioFile(forWriting: staging,
                                                           settings: input.processingFormat.settings)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 16_384)
                else { throw SpeechError.invalidAudio }
                input.framePosition = start
                while input.framePosition < end {
                    try input.read(into: buffer, frameCount: AVAudioFrameCount(min(16_384, end - input.framePosition)))
                    guard buffer.frameLength > 0 else { throw SpeechError.invalidAudio }
                    try writer?.write(from: buffer)
                }
                writer = nil
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.path)
                try fm.moveItem(at: staging, to: output)
                return MeetingAudioClip(index: index, url: output)
            } catch {
                try? fm.removeItem(at: staging)
                throw error
            }
        }
    }
}
