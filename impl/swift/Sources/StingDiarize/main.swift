import AVFoundation
import CoreML
import Darwin
import OSLog
import FluidAudio
import Foundation
import StingSpeech

/// Local files or raw 16 kHz mono Float32 stdin. No microphone or network access.
@main enum StingDiarize {
    static func main() async {
        do { try await run() }
        catch {
            let code = error as NSError
            Logger(subsystem: "run.lambda.sting.prototype", category: "meeting-analysis")
                .error("Speaker worker failed domain=\(code.domain, privacy: .public) code=\(code.code)")
            exit(EXIT_FAILURE)
        }
    }

    private static func run() async throws {
        let args = CommandLine.arguments
        guard args.count == 5 || (args.count == 6 && args[3] == "--live") else {
            throw SpeechError.invalidAudio
        }
        let live = args[3] == "--live"
        let began = ProcessInfo.processInfo.systemUptime
        let config = Nemotron3Config.fast32
        let models = try await Nemotron3Models.load(config: config,
            directory: URL(fileURLWithPath: args[1]), computeUnits: .cpuAndNeuralEngine)
        let diarizer = Nemotron3Diarizer(config: config, models: models)
        var timing = MeetingTiming(modelLoadSeconds: ProcessInfo.processInfo.systemUptime - began, live: live)
        let transcriber = ParakeetTranscriber(directory: URL(fileURLWithPath: args[2]),
                                               computePolicy: .gpuEncoderCPUDecoder)
        let sampleRate = 16_000
        let maxWindow = 12.0
        let scratch = live && args.count == 5 ? FileManager.default.temporaryDirectory
            .appendingPathComponent("speaker-audio-" + UUID().uuidString) : nil
        if let scratch {
            FileManager.default.createFile(atPath: scratch.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        defer { if let scratch { try? FileManager.default.removeItem(at: scratch) } }
        let localWriter = try scratch.map { try FileHandle(forWritingTo: $0) }
        let liveReader = try (scratch ?? (args.count == 6 ? URL(fileURLWithPath: args[5]) : nil))
            .map { try FileHandle(forReadingFrom: $0) }
        let offlineReader = live ? nil : try AVAudioFile(forReading: URL(fileURLWithPath: args[3]),
            commonFormat: .pcmFormatFloat32, interleaved: false)
        defer { try? localWriter?.close(); try? liveReader?.close() }
        var frames = 0
        var activity = SpeakerActivityAccumulator()
        var cached: [String: String] = [:]
        let output = URL(fileURLWithPath: args[4])
        func publish(_ segments: [SpeakerSegment], complete: Bool) throws {
            timing.audioSeconds = Double(frames) / Double(sampleRate)
            timing.wallSeconds = ProcessInfo.processInfo.systemUptime - began
            timing.updates += 1
            var report = SpeakerDiarization(status: complete ? .complete : .pending, segments: segments)
            report.timing = timing
            try report.validate(duration: timing.audioSeconds)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: output, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: output.path)
        }
        func recognize(_ detected: [SpeakerSegment], complete: Bool) async throws {
            // Publish speaker boundaries before ASR. Stable closed turns are recognized once.
            var windows: [SpeakerSegment] = []
            for segment in detected {
                var start = segment.start
                while start < segment.end {
                    let end = min(segment.end, start + maxWindow)
                    windows.append(SpeakerSegment(speaker: segment.speaker, start: start, end: end))
                    start = end
                }
            }
            windows.sort { lhs, rhs in
                if lhs.start == rhs.start { return lhs.speaker < rhs.speaker }
                return lhs.start < rhs.start
            }
            var turns = windows.map { segment -> SpeakerSegment in
                let key = "\(segment.speaker):\(segment.start):\(segment.end)"
                return .init(speaker: segment.speaker, start: segment.start, end: segment.end, text: cached[key])
            }
            try publish(turns, complete: false)
            for (index, segment) in windows.enumerated() {
                let key = "\(segment.speaker):\(segment.start):\(segment.end)"
                guard cached[key] == nil else { continue }
                // Hold a short right context before committing a live boundary.
                guard complete || segment.end < Double(frames) / Double(sampleRate) - 0.5 else { continue }
                let start = max(0, Int(segment.start * 16_000))
                let end = min(frames, Int(segment.end * Double(sampleRate)))
                guard end > start else { continue }
                let tick = ProcessInfo.processInfo.systemUptime
                var window = try readWindow(start: start, count: end - start)
                window.append(contentsOf: repeatElement(0, count: 4_000))
                let text = try await transcriber.transcribe(.init(samples: window, sampleRate: 16_000))
                timing.transcriptionSeconds += ProcessInfo.processInfo.systemUptime - tick
                cached[key] = text
                turns[index] = SpeakerSegment(speaker: segment.speaker, start: segment.start, end: segment.end, text: text)
                try publish(turns, complete: false)
            }
            if complete { try publish(turns, complete: true) }
        }
        func readWindow(start: Int, count: Int) throws -> [Float] {
            if let liveReader {
                let bytes = count * MemoryLayout<Float>.size
                try liveReader.seek(toOffset: UInt64(start) * UInt64(MemoryLayout<Float>.size))
                guard let data = try liveReader.read(upToCount: bytes), data.count == bytes else {
                    throw SpeechError.invalidAudio
                }
                return data.withUnsafeBytes { raw in
                    (0..<count).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
                }
            }
            guard let offlineReader,
                let buffer = AVAudioPCMBuffer(pcmFormat: offlineReader.processingFormat, frameCapacity: AVAudioFrameCount(count))
            else { throw SpeechError.invalidAudio }
            offlineReader.framePosition = Int64(start)
            try offlineReader.read(into: buffer, frameCount: AVAudioFrameCount(count))
            guard let data = buffer.floatChannelData?[0], Int(buffer.frameLength) == count else { throw SpeechError.invalidAudio }
            return Array(UnsafeBufferPointer(start: data, count: count))
        }
        func consume(_ chunk: [Float]) async throws {
            if let localWriter {
                try chunk.withUnsafeBytes { try localWriter.write(contentsOf: Data($0)) }
            }
            frames += chunk.count
            let tick = ProcessInfo.processInfo.systemUptime
            diarizer.appendAudio(chunk)
            var changed = false
            for result in try diarizer.processBufferedAudio() {
                try activity.append(probabilities: result.probabilities, frameCount: result.frameCount)
                changed = true
            }
            timing.diarizationSeconds += ProcessInfo.processInfo.systemUptime - tick
            if live, changed {
                try await recognize(activity.snapshot(duration: Double(frames) / Double(sampleRate)), complete: false)
            }
        }
        if live {
            var pending = Data()
            while let data = try FileHandle.standardInput.read(upToCount: 64_000), !data.isEmpty {
                pending.append(data)
                while pending.count >= 64_000 {
                    let chunk = pending.prefix(64_000).withUnsafeBytes { raw in
                        (0..<16_000).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
                    }
                    pending.removeFirst(64_000)
                    try await consume(chunk)
                }
            }
            guard pending.count % 4 == 0 else { throw SpeechError.invalidAudio }
            if !pending.isEmpty {
                let chunk = pending.withUnsafeBytes { raw in
                    (0..<(pending.count / 4)).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
                }
                try await consume(chunk)
            }
        } else {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[3]),
                                      commonFormat: .pcmFormatFloat32, interleaved: false)
            guard file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_000)
            else { throw SpeechError.invalidAudio }
            while file.framePosition < file.length {
                try file.read(into: buffer, frameCount: 16_000)
                guard buffer.frameLength > 0 else { throw SpeechError.invalidAudio }
                try await consume(Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))))
            }
        }
        let tick = ProcessInfo.processInfo.systemUptime
        for chunk in try diarizer.finishStream() {
            try activity.append(probabilities: chunk.probabilities, frameCount: chunk.frameCount)
        }
        timing.diarizationSeconds += ProcessInfo.processInfo.systemUptime - tick
        try await recognize(activity.finish(duration: Double(frames) / Double(sampleRate)), complete: true)
    }
}
