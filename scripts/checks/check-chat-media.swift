import StingAppKit
import AppKit
import AVFoundation

/// Validate the local fixtures and the production audio owner, without a provider.
@main enum ChatMediaCheck {
    @MainActor static func main() async throws {
        let base = FileManager.default.currentDirectoryPath
        precondition(NSImage(contentsOfFile: base + "/assets/brand/StingAppIcon.png") != nil)
        let video = AVURLAsset(
            url: URL(fileURLWithPath: base + "/dist/chat-qa/assets/motion-demo.mp4"))
        let playable = try await video.load(.isPlayable)
        let duration = try await video.load(.duration)
        precondition(playable && CMTimeGetSeconds(duration) > 1.8)
        var states: [String?] = []
        let audio = InlineAudioPlayback { states.append($0) }
        let url = URL(fileURLWithPath: base + "/dist/chat-qa/assets/tone.wav")
        try audio.toggle(resourceID: "qa-audio", url: url)
        precondition(states.last! == "qa-audio", "Starting playback must update the rendered state")
        try audio.toggle(resourceID: "qa-audio", url: url)
        precondition(states.last! == nil, "Toggling again must stop playback and reset the state")
        print(
            "Chat media passed: PNG decoded, MP4 is playable with a two-second duration, production WAV playback starts/stops and updates state"
        )
    }
}
