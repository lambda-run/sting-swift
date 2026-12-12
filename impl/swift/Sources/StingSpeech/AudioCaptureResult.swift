import Foundation
import AVFoundation

public struct AudioCaptureResult: Sendable {
    public enum Health: Sendable {
        case ready, tooShort, noInput, silent, unsupportedFormat, overflow
    }
    public let recording: PCMRecording
    public let elapsed: Double
    public let receivedBuffers: Int
    public let unsupportedBuffers: Int
    public let overflowed: Bool
    public let audioURL: URL?
    public init(
        recording: PCMRecording, elapsed: Double, receivedBuffers: Int, unsupportedBuffers: Int = 0,
        overflowed: Bool = false, audioURL: URL? = nil
    ) {
        self.recording = recording
        self.elapsed = elapsed
        self.receivedBuffers = receivedBuffers
        self.unsupportedBuffers = unsupportedBuffers
        self.overflowed = overflowed
        self.audioURL = audioURL
    }
    public var health: Health {
        if overflowed { return .overflow }
        if elapsed < 0.3 { return .tooShort }
        if recording.samples.isEmpty {
            return unsupportedBuffers > 0 ? .unsupportedFormat : .noInput
        }
        if recording.duration < 0.3 { return .tooShort }
        return recording.samples.contains { $0.isFinite && abs($0) > 0.00001 } ? .ready : .silent
    }
}

public extension PCMRecording {
    /// Copy audio on the capture thread; only plain sample values cross executors.
    static func copyMonoSamples(from buffer: AVAudioPCMBuffer) -> [Float]? {
        let frames = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        guard channels > 0 else { return nil }
        let buffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let interleaved = buffer.format.isInterleaved
        let stride = interleaved ? channels : 1
        var result = [Float](repeating: 0, count: frames)
        for channel in 0..<channels {
            let bufferIndex = interleaved ? 0 : channel, offset = interleaved ? channel : 0
            guard bufferIndex < buffers.count, let data = buffers[bufferIndex].mData else {
                return nil
            }
            let sampleBytes: Int
            switch buffer.format.commonFormat {
            case .pcmFormatFloat32, .pcmFormatInt32: sampleBytes = 4
            case .pcmFormatFloat64: sampleBytes = 8
            case .pcmFormatInt16: sampleBytes = 2
            default: return nil
            }
            guard
                frames == 0
                    || ((frames - 1) * stride + offset + 1) * sampleBytes
                        <= Int(buffers[bufferIndex].mDataByteSize)
            else { return nil }
            for frame in 0..<frames {
                let index = frame * stride + offset
                let value: Float
                switch buffer.format.commonFormat {
                case .pcmFormatFloat32: value = data.assumingMemoryBound(to: Float.self)[index]
                case .pcmFormatFloat64:
                    value = Float(data.assumingMemoryBound(to: Double.self)[index])
                case .pcmFormatInt16:
                    value = Float(data.assumingMemoryBound(to: Int16.self)[index]) / 32768
                case .pcmFormatInt32:
                    value = Float(
                        Double(data.assumingMemoryBound(to: Int32.self)[index]) / 2147483648)
                default: return nil
                }
                result[frame] += (value.isFinite ? value : 0) / Float(channels)
            }
        }
        return result
    }
}
