import AVFoundation
import CoreML
import FluidAudio
import Foundation
import StingSpeech

/// Local files or raw 16 kHz mono Float32 stdin. No microphone or network access.
@main enum StingDiarize {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 5 else { throw SpeechError.invalidAudio }
        let live = args[3] == "--live"
        let began = ProcessInfo.processInfo.systemUptime
        let config = Nemotron3Config.fast32
        let models = try await Nemotron3Models.load(config: config,
            directory: URL(fileURLWithPath: args[1]), computeUnits: .cpuAndNeuralEngine)
        let diarizer = Nemotron3Diarizer(config: config, models: models)
        var timing = MeetingTiming(modelLoadSeconds: ProcessInfo.processInfo.systemUptime - began, live: live)
        let transcriber = ParakeetTranscriber(directory: URL(fileURLWithPath: args[2]),
                                               computePolicy: .gpuEncoderCPUDecoder)
        var samples: [Float] = []
        var activity = SpeakerActivityAccumulator()
        var cached: [String: String] = [:]
        let output = URL(fileURLWithPath: args[4])
        func publish(_ segments: [SpeakerSegment], complete: Bool) throws {
            timing.audioSeconds = Double(samples.count) / 16_000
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
            var turns = detected.map { segment -> SpeakerSegment in
                let key = "\(segment.speaker):\(segment.start):\(segment.end)"
                return .init(speaker: segment.speaker, start: segment.start, end: segment.end, text: cached[key])
            }
            try publish(turns, complete: false)
            for (index, segment) in detected.enumerated() {
                let key = "\(segment.speaker):\(segment.start):\(segment.end)"
                guard cached[key] == nil else { continue }
                // Hold a short right context before committing a live boundary.
                guard complete || segment.end < Double(samples.count) / 16_000 - 0.5 else { continue }
                let start = max(0, Int(segment.start * 16_000))
                let end = min(samples.count, Int(segment.end * 16_000))
                guard end > start else { continue }
                let tick = ProcessInfo.processInfo.systemUptime
                var window = Array(samples[start..<end])
                window.append(contentsOf: repeatElement(0, count: 4_000))
                let text = try await transcriber.transcribe(.init(samples: window, sampleRate: 16_000))
                timing.transcriptionSeconds += ProcessInfo.processInfo.systemUptime - tick
                cached[key] = text
                turns[index] = .init(speaker: segment.speaker, start: segment.start, end: segment.end, text: text)
                try publish(turns, complete: false)
            }
            if complete { try publish(turns, complete: true) }
        }
        func consume(_ chunk: [Float]) async throws {
            guard samples.count + chunk.count <= 16_000 * 60 * 180 else { throw SpeechError.invalidAudio }
            samples.append(contentsOf: chunk)
            let tick = ProcessInfo.processInfo.systemUptime
            diarizer.appendAudio(chunk)
            var changed = false
            for result in try diarizer.processBufferedAudio() {
                try activity.append(probabilities: result.probabilities, frameCount: result.frameCount)
                changed = true
            }
            timing.diarizationSeconds += ProcessInfo.processInfo.systemUptime - tick
            if live, changed {
                try await recognize(activity.snapshot(duration: Double(samples.count) / 16_000), complete: false)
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
        try await recognize(activity.finish(duration: Double(samples.count) / 16_000), complete: true)
    }
}
