import AVFoundation

/// Keeps converter state across microphone callbacks so resampling does not
/// repeatedly lose filter tails or fractional frames at packet boundaries.
public final class PCMStreamResampler {
    private let outputRate: Double
    private var converter: AVAudioConverter?
    private var inputRate: Double?

    public init(outputRate: Double = 16_000) { self.outputRate = outputRate }

    public func append(_ recording: PCMRecording) throws -> [Float] {
        guard recording.sampleRate.isFinite, recording.sampleRate > 0 else {
            throw SpeechError.invalidAudio
        }
        var output: [Float] = []
        if let inputRate, inputRate != recording.sampleRate { output = try finish() }
        inputRate = recording.sampleRate
        guard recording.sampleRate != outputRate else { return output + recording.samples }
        if converter == nil {
            guard
                let source = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32, sampleRate: recording.sampleRate, channels: 1,
                    interleaved: false),
                let target = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32, sampleRate: outputRate, channels: 1,
                    interleaved: false),
                let newConverter = AVAudioConverter(from: source, to: target)
            else { throw SpeechError.invalidAudio }
            newConverter.primeMethod = .none
            converter = newConverter
        }
        guard let converter, !recording.samples.isEmpty else { return output }
        guard
            let source = AVAudioPCMBuffer(
                pcmFormat: converter.inputFormat,
                frameCapacity: AVAudioFrameCount(recording.samples.count))
        else { throw SpeechError.invalidAudio }
        source.frameLength = source.frameCapacity
        recording.samples.withUnsafeBufferPointer { values in
            source.floatChannelData![0].update(from: values.baseAddress!, count: values.count)
        }
        output += try convert(source, final: false)
        return output
    }

    public func finish() throws -> [Float] {
        defer {
            converter = nil
            inputRate = nil
        }
        return try convert(nil, final: true)
    }

    private func convert(_ source: AVAudioPCMBuffer?, final: Bool) throws -> [Float] {
        guard let converter else { return [] }
        let capacity = max(
            256,
            Int(
                ceil(
                    Double(source?.frameLength ?? 0) * outputRate / converter.inputFormat.sampleRate
                )) + 256)
        guard
            let output = AVAudioPCMBuffer(
                pcmFormat: converter.outputFormat, frameCapacity: AVAudioFrameCount(capacity))
        else { throw SpeechError.invalidAudio }
        var supplied = false, error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if !supplied, let source {
                supplied = true
                state.pointee = .haveData
                return source
            }
            state.pointee = final ? .endOfStream : .noDataNow
            return nil
        }
        if let error { throw error }
        guard status != .error else { throw SpeechError.invalidAudio }
        return Array(
            UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }
}
