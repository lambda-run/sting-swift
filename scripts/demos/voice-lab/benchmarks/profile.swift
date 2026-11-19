import Foundation
import StingSpeech

@main
struct Profile {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 5, let policy = ParakeetTranscriber.ComputePolicy(rawValue: args[3])
        else {
            fatalError("Usage: profile MODELS AUDIO POLICY OUTPUT")
        }
        let audio = try PCMRecording.read(URL(fileURLWithPath: args[2])).resampled(to: 16_000)
        let model = ParakeetTranscriber(
            directory: URL(fileURLWithPath: args[1]), computePolicy: policy, profiling: true)
        let began = ProcessInfo.processInfo.systemUptime
        try await model.prepare()
        let prepared = ProcessInfo.processInfo.systemUptime
        var records: [[String: Any]] = []
        // First prediction is separate from warm predictions; no silence-only
        // warmup that could skip token-emitting decoder paths.
        for duration in [0.5, 0.5, 1.5, 3.0, audio.duration, audio.duration] {
            let pcm = PCMRecording(
                samples: Array(audio.samples.prefix(Int(duration * 16_000))), sampleRate: 16_000)
            let start = ProcessInfo.processInfo.systemUptime
            let text = try await model.transcribe(pcm)
            let end = ProcessInfo.processInfo.systemUptime
            let spans = await model.lastProfile
            records.append([
                "audioSeconds": pcm.duration, "milliseconds": (end - start) * 1000, "text": text,
                "stages": spans.map {
                    ["stage": $0.stage, "milliseconds": ($0.end - $0.start) * 1000] as [String: Any]
                },
            ])
            print(
                "\(policy.rawValue): \(String(format:"%.1f",pcm.duration)) s → \(String(format:"%.0f",(end-start)*1000)) ms · \(text)"
            )
        }
        let result: [String: Any] = [
            "policy": policy.rawValue, "prepareMs": (prepared - began) * 1000, "runs": records,
        ]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: args[4]))
    }
}
