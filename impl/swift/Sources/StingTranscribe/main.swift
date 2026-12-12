import Foundation
import StingSpeech

@main struct Transcribe {
    static func main() async throws {
        guard CommandLine.arguments.count == 3 else {
            print("Usage: sting-transcribe MODEL_DIRECTORY AUDIO_FILE")
            return
        }
        let adapter = ParakeetTranscriber(directory: URL(fileURLWithPath: CommandLine.arguments[1]))
        let recording = try PCMRecording.read(URL(fileURLWithPath: CommandLine.arguments[2]))
        print(try await adapter.transcribe(recording))
    }
}
