import Foundation
import AVFoundation
import CoreML
import Darwin
import FluidAudio

func memory() -> [String: UInt64] {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return [
        "physicalFootprintBytes": status == KERN_SUCCESS ? info.phys_footprint : 0,
        "residentBytes": status == KERN_SUCCESS ? info.resident_size : 0,
        "peakResidentBytes": UInt64(max(0, usage.ru_maxrss)),
    ]
}
@main enum Probe {
    static func main() async throws {
        guard CommandLine.arguments.count == 4 else { fatalError("models audio.wav output.json") }
        let baseline = memory(), began = Date()
        let config = Nemotron3Config.fast32
        let models = try await Nemotron3Models.load(
            config: config,
            directory: URL(fileURLWithPath: CommandLine.arguments[1]),
            computeUnits: .cpuAndNeuralEngine)
        let loaded = memory(), loadSeconds = Date().timeIntervalSince(began)
        let file = try AVAudioFile(
            forReading: URL(fileURLWithPath: CommandLine.arguments[2]),
            commonFormat: .pcmFormatFloat32, interleaved: false)
        guard file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { fatalError("16 kHz mono fixture required") }
        try file.read(into: buffer)
        let samples = Array(
            UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        let diarizer = Nemotron3Diarizer(config: config, models: models)
        var trials: [[String: Any]] = []
        for index in 0..<3 {
            let start = Date()
            let (probabilities, frames) = try diarizer.processComplete(samples)
            let segments = Nemotron3Diarizer.segments(
                probabilities: probabilities, frameCount: frames)
            trials.append([
                "trial": index + 1, "seconds": Date().timeIntervalSince(start), "memory": memory(),
                "speakers": Set(segments.map(\.speakerIndex)).count,
                "segments": segments.map {
                    [
                        "speaker": Double($0.speakerIndex), "start": Double($0.startSeconds),
                        "end": Double($0.endSeconds),
                    ]
                },
            ])
            print("Trial", index + 1, "complete; memory", memory())
        }
        let report: [String: Any] = [
            "model": "Nemotron3 fast32 Core ML", "compute": "cpuAndNeuralEngine",
            "physicalRAMBytes": ProcessInfo.processInfo.physicalMemory,
            "audioSeconds": Double(samples.count) / 16000,
            "fixture": "two synthetic voices; not an accuracy benchmark",
            "modelLoadSeconds": loadSeconds, "baseline": baseline, "afterLoad": loaded,
            "trials": trials,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
        print("Report", CommandLine.arguments[3])
    }
}
