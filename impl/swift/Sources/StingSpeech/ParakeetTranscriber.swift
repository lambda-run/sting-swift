import Foundation
import CoreML

/// Our greedy TDT adapter for the pinned FluidInference Core ML conversion of NVIDIA Parakeet v3.
/// Model objects and decoder state never escape this actor.
public actor ParakeetTranscriber: SpeechTranscribing {
    /// Core ML chooses actual placement within these allowed compute units.
    /// Keep the previous policies available for reproducible lab comparisons.
    public enum ComputePolicy: String, CaseIterable, Sendable, Codable {
        case baseline, gpuEncoderCPUDecoder, neuralEncoderCPUDecoder, automatic
    }
    public struct ProfileSpan: Sendable, Codable {
        public let stage: String
        public let start: Double
        public let end: Double
    }
    public private(set) var lastProfile: [ProfileSpan] = []
    private let directory: URL
    private let computePolicy: ComputePolicy
    private let profiling: Bool
    private let idleTimeout: Duration?
    private var idleRelease: Task<Void, Never>?
    private var preprocessor: MLModel?, encoder: MLModel?, decoder: MLModel?, joint: MLModel?
    private var vocabulary: [String: String] = [:]
    private var warmedUp = false
    public init(
        directory: URL, computePolicy: ComputePolicy = .neuralEncoderCPUDecoder,
        profiling: Bool = false, idleTimeout: Duration? = nil
    ) {
        self.directory = directory
        self.computePolicy = computePolicy
        self.profiling = profiling
        self.idleTimeout = idleTimeout
    }
    deinit { idleRelease?.cancel() }

    public func prepare() throws {
        try loadModels()
        scheduleIdleRelease()
    }
    private func loadModels() throws {
        guard preprocessor == nil else { return }
        guard
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent("parakeet_vocab.json").path)
        else { throw SpeechError.missingModels }
        func load(_ name: String) throws -> MLModel {
            let config = MLModelConfiguration()
            switch computePolicy {
            case .baseline: config.computeUnits = .cpuAndGPU
            case .automatic: config.computeUnits = .all
            case .gpuEncoderCPUDecoder:
                config.computeUnits = name == "Encoder_v2" ? .cpuAndGPU : .cpuOnly
            case .neuralEncoderCPUDecoder:
                config.computeUnits = name == "Encoder_v2" ? .cpuAndNeuralEngine : .cpuOnly
            }
            return try MLModel(
                contentsOf: directory.appendingPathComponent(name + ".mlmodelc"),
                configuration: config)
        }
        let p = try load("Preprocessor"), e = try load("Encoder_v2"), d = try load("Decoder"),
            j = try load("JointDecision")
        vocabulary = try JSONDecoder().decode(
            [String: String].self,
            from: Data(contentsOf: directory.appendingPathComponent("parakeet_vocab.json")))
        preprocessor = p
        encoder = e
        decoder = d
        joint = j
    }
    /// Run Core ML's first prediction ahead of live input when a caller wants prewarming.
    public func warmUp() throws {
        try loadModels()
        defer { scheduleIdleRelease() }
        guard !warmedUp else { return }
        _ = try decode(Array(repeating: 0, count: 8_000))
        warmedUp = true
    }
    public func transcribe(_ recording: PCMRecording) async throws -> String {
        lastProfile.removeAll(keepingCapacity: true)
        try loadModels()
        defer { scheduleIdleRelease() }
        let pcm = try recording.resampled(to: 16_000)
        guard !pcm.samples.isEmpty else { return "" }
        var pieces: [String] = []
        for start in stride(from: 0, to: pcm.samples.count, by: 240_000) {
            try Task.checkCancellation()
            pieces.append(
                try decode(Array(pcm.samples[start..<min(pcm.samples.count, start + 240_000)])))
        }
        return pieces.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func scheduleIdleRelease() {
        guard let idleTimeout else { return }
        idleRelease?.cancel()
        idleRelease = Task { [weak self] in
            do { try await Task.sleep(for: idleTimeout) } catch { return }
            await self?.releaseModels()
        }
    }
    private func releaseModels() {
        guard !Task.isCancelled else { return }
        preprocessor = nil
        encoder = nil
        decoder = nil
        joint = nil
        vocabulary.removeAll()
        warmedUp = false
        idleRelease = nil
    }
    private func array(_ shape: [Int], integer: Bool = false) throws -> MLMultiArray {
        let result = try MLMultiArray(
            shape: shape.map(NSNumber.init), dataType: integer ? .int32 : .float32)
        if integer {
            result.dataPointer.assumingMemoryBound(to: Int32.self).initialize(
                repeating: 0, count: result.count)
        } else {
            result.dataPointer.assumingMemoryBound(to: Float.self).initialize(
                repeating: 0, count: result.count)
        }
        return result
    }
    private func tensor(_ result: any MLFeatureProvider, _ name: String) throws -> MLMultiArray {
        guard let value = result.featureValue(for: name)?.multiArrayValue else {
            throw SpeechError.invalidModel(name)
        }
        return value
    }
    private func predict(_ model: MLModel, _ values: [String: MLMultiArray]) throws
        -> any MLFeatureProvider
    {
        try model.prediction(from: MLDictionaryFeatureProvider(dictionary: values))
    }
    private func decode(_ samples: [Float]) throws -> String {
        let started = profiling ? ProcessInfo.processInfo.systemUptime : 0
        let audio = try array([1, 240_000]), length = try array([1], integer: true)
        samples.withUnsafeBufferPointer {
            audio.dataPointer.assumingMemoryBound(to: Float.self).update(
                from: $0.baseAddress!, count: samples.count)
        }
        length[0] = NSNumber(value: samples.count)
        let mel = try predict(preprocessor!, ["audio_signal": audio, "audio_length": length])
        let preprocessed = profiling ? ProcessInfo.processInfo.systemUptime : 0
        let encoded = try predict(
            encoder!, ["mel": tensor(mel, "mel"), "mel_length": tensor(mel, "mel_length")])
        let encodedAt = profiling ? ProcessInfo.processInfo.systemUptime : 0
        let frames = try tensor(encoded, "encoder"),
            frameCount = try tensor(encoded, "encoder_length")[0].intValue
        guard frames.shape.map(\.intValue) == [1, 1024, 188], frames.dataType == .float32,
            frameCount >= 0, frameCount <= 188
        else { throw SpeechError.invalidModel("encoder shape") }
        let blank = 8192
        let targets = try array([1, 1], integer: true),
            targetLength = try array([1], integer: true), step = try array([1, 1024, 1])
        targetLength[0] = 1
        targets[0] = NSNumber(value: blank)
        var h = try array([2, 1, 640]), c = try array([2, 1, 640])
        var prediction = try predict(
            decoder!, ["targets": targets, "target_length": targetLength, "h_in": h, "c_in": c])
        let encodedValues = frames.dataPointer.assumingMemoryBound(to: Float.self)
        let channelStride = frames.strides[1].intValue, frameStride = frames.strides[2].intValue
        let stepValues = step.dataPointer.assumingMemoryBound(to: Float.self)
        var t = 0, emittedAtFrame = 0, tokens: [Int] = []
        while t < frameCount {
            try Task.checkCancellation()
            for channel in 0..<1024 {
                stepValues[channel] = encodedValues[channel * channelStride + t * frameStride]
            }
            let decision = try predict(
                joint!, ["encoder_step": step, "decoder_step": tensor(prediction, "decoder")])
            let token = try tensor(decision, "token_id")[0].intValue
            let duration = try tensor(decision, "duration")[0].intValue
            guard token >= 0, token <= blank, (0...4).contains(duration) else {
                throw SpeechError.invalidModel("TDT decision")
            }
            if token != blank {
                tokens.append(token)
                emittedAtFrame += 1
                h = try tensor(prediction, "h_out")
                c = try tensor(prediction, "c_out")
                targets[0] = NSNumber(value: token)
                prediction = try predict(
                    decoder!,
                    ["targets": targets, "target_length": targetLength, "h_in": h, "c_in": c])
            }
            let advance: Int
            if duration > 0 {
                advance = duration
            } else if token == blank || emittedAtFrame >= 10 {
                advance = 1
            } else {
                advance = 0
            }
            if advance > 0 {
                t += advance
                emittedAtFrame = 0
            }
        }
        let text = tokens.compactMap { vocabulary[String($0)] }.joined().replacingOccurrences(
            of: "▁", with: " "
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        if profiling {
            lastProfile += [
                ProfileSpan(stage: "Preprocessor", start: started, end: preprocessed),
                ProfileSpan(stage: "Encoder", start: preprocessed, end: encodedAt),
                ProfileSpan(
                    stage: "Decoder + joint", start: encodedAt,
                    end: ProcessInfo.processInfo.systemUptime),
            ]
        }
        return text
    }
}
