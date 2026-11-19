import Foundation
import StingMicrophoneProtocol

/// Bounded binary messages from the disposable microphone process. Audio is
/// mono Float32, preceded by its sample rate; no transcripts cross this pipe.
public enum MicrophoneWireEvent: Sendable {
    case prepared(Double)
    case started
    case samples(PCMRecording)
    case stopped
    case failure(String)
}

public struct MicrophoneWireDecoder: Sendable {
    private static let headerBytes = Int(StingMicrophoneFrameHeaderBytes)
    private static let rateBytes = Int(StingMicrophoneRateBytes)
    private static let sampleBytes = Int(StingMicrophoneSampleBytes)
    private var buffer = Data()
    public init() {}
    public mutating func append(_ data: Data) throws -> [MicrophoneWireEvent] {
        buffer.append(data)
        var events: [MicrophoneWireEvent] = []
        while buffer.count >= Self.headerBytes {
            let kind = StingMicrophoneFrameKind(rawValue: UInt32(buffer[buffer.startIndex]))
            let size = buffer.withUnsafeBytes {
                Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 1, as: UInt32.self)))
            }
            guard size <= Int(StingMicrophoneMaximumPayloadBytes) else {
                throw SpeechError.invalidAudio
            }
            guard buffer.count >= size + Self.headerBytes else { break }
            let payload = Data(buffer.dropFirst(Self.headerBytes).prefix(size))
            switch kind {
            case StingMicrophoneFramePrepared, StingMicrophoneFrameSamples:
                guard size >= Self.rateBytes,
                    (kind == StingMicrophoneFramePrepared && size == Self.rateBytes
                        || kind == StingMicrophoneFrameSamples
                            && (size - Self.rateBytes) % Self.sampleBytes == 0)
                else { throw SpeechError.invalidAudio }
                let rate = payload.withUnsafeBytes {
                    Double(bitPattern: UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)))
                }
                guard rate.isFinite, rate > 0 else { throw SpeechError.invalidAudio }
                if kind == StingMicrophoneFramePrepared {
                    events.append(.prepared(rate))
                } else {
                    let samples = payload.withUnsafeBytes { bytes in
                        stride(from: Self.rateBytes, to: size, by: Self.sampleBytes).map {
                            Float(
                                bitPattern: UInt32(
                                    littleEndian: bytes.loadUnaligned(
                                        fromByteOffset: $0, as: UInt32.self)))
                        }
                    }
                    events.append(.samples(PCMRecording(samples: samples, sampleRate: rate)))
                }
            case StingMicrophoneFrameStarted:
                guard size == 0 else { throw SpeechError.invalidAudio }
                events.append(.started)
            case StingMicrophoneFrameStopped:
                guard size == 0 else { throw SpeechError.invalidAudio }
                events.append(.stopped)
            case StingMicrophoneFrameFailure:
                events.append(.failure(String(decoding: payload, as: UTF8.self)))
            default: throw SpeechError.invalidAudio
            }
            buffer.removeFirst(size + Self.headerBytes)
        }
        return events
    }
    public var hasIncompleteMessage: Bool { !buffer.isEmpty }
}
