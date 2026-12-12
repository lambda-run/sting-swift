import Foundation
import AVFoundation

public struct PCMRecording: Sendable {
    public var samples: [Float]
    public var sampleRate: Double
    public init(samples: [Float], sampleRate: Double) {
        self.samples = samples
        self.sampleRate = sampleRate
    }
    public var duration: Double { Double(samples.count) / sampleRate }
    public static func read(_ url: URL) throws -> Self {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, file.length <= Int64(UInt32.max) else {
            throw SpeechError.invalidAudio
        }
        // AVAudioFile may return a short read before EOF, even for uncompressed CAF.
        let capacity = AVAudioFrameCount(min(file.length, 65_536))
        guard
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity)
        else { throw SpeechError.invalidAudio }
        var samples: [Float] = []
        samples.reserveCapacity(Int(file.length))
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: capacity)
            guard buffer.frameLength > 0, let chunk = copyMonoSamples(from: buffer) else {
                throw SpeechError.invalidAudio
            }
            samples.append(contentsOf: chunk)
        }
        return Self(samples: samples, sampleRate: buffer.format.sampleRate)
    }
    public func resampled(to rate: Double) throws -> Self {
        guard sampleRate.isFinite, sampleRate > 0, rate > 0 else { throw SpeechError.invalidAudio }
        if sampleRate == rate { return self }
        guard
            let input = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1,
                interleaved: false),
            let output = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: input, to: output),
            let source = AVAudioPCMBuffer(
                pcmFormat: input, frameCapacity: AVAudioFrameCount(samples.count)),
            let result = AVAudioPCMBuffer(
                pcmFormat: output,
                frameCapacity: AVAudioFrameCount(
                    ceil(Double(samples.count) * rate / sampleRate) + 64))
        else { throw SpeechError.invalidAudio }
        source.frameLength = source.frameCapacity
        samples.withUnsafeBufferPointer {
            if let base = $0.baseAddress {
                source.floatChannelData![0].update(from: base, count: samples.count)
            }
        }
        var supplied = false, error: NSError?
        let status = converter.convert(to: result, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .endOfStream
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return source
        }
        if let error { throw error }
        guard status != .error else { throw SpeechError.invalidAudio }
        return Self(
            samples: Array(
                UnsafeBufferPointer(
                    start: result.floatChannelData![0], count: Int(result.frameLength))),
            sampleRate: rate)
    }
}
public protocol SpeechTranscribing: Sendable {
    func transcribe(_ recording: PCMRecording) async throws -> String
}
public enum SpeechError: Error, LocalizedError {
    case invalidAudio, missingModels
    case invalidModel(String)
    public var errorDescription: String? {
        switch self {
        case .invalidAudio: "The recording could not be read."
        case .missingModels:
            "Parakeet models are missing. Install them with scripts/fetch-parakeet.py."
        case .invalidModel(let name): "Parakeet returned an invalid tensor: \(name)."
        }
    }
}

/// Fixed 40 ms time bins. Independent of microphone callback size or rendering FPS.
public struct AudioEnvelope: Sendable {
    public private(set) var levels: [Float] = []
    private var sum: Double = 0, peak: Float = 0, count = 0
    private let window: Int
    public init(sampleRate: Double) { window = max(1, Int(sampleRate * 0.04)) }
    public mutating func append(_ samples: [Float]) {
        for value in samples {
            let x = value.isFinite ? min(1, abs(value)) : 0
            sum += Double(x * x)
            peak = max(peak, x)
            count += 1
            if count == window {
                let rms = sqrt(sum / Double(count))
                // Log amplitude maps quiet speech to useful heights without changing the audio.
                let db = 20 * log10(max(0.00001, 0.8 * rms + 0.2 * Double(peak)))
                levels.append(Float(min(1, max(0, (db + 55) / 55))))
                if levels.count > 64 { levels.removeFirst(levels.count - 64) }
                sum = 0
                peak = 0
                count = 0
            }
        }
    }
}
