import AVFoundation

/// The collector writes PCM incrementally; the UI never holds a full recording.
public actor AudioRecordingFile {
    private let url: URL
    private var file: AVAudioFile?
    private let format: AVAudioFormat

    public init(sampleRate: Double) throws {
        guard
            let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                channels: 1, interleaved: false)
        else { throw SpeechError.invalidAudio }
        self.format = format
        url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("caf")
        file = try AVAudioFile(forWriting: url, settings: format.settings)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func append(_ samples: [Float]) throws {
        guard let file, !samples.isEmpty else { return }
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        else {
            throw SpeechError.invalidAudio
        }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
        }
        try file.write(from: buffer)
    }

    public func finish() -> URL {
        file = nil
        return url
    }
    public func discard() {
        file = nil
        try? FileManager.default.removeItem(at: url)
    }
}
