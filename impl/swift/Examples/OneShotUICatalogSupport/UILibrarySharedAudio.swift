import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static let sharedAudioPlayID = "media.compact.full.play"
    static let sharedAudioSeekID = "media.compact.full.seek"
    static let sharedAudioRetryID = "media.compact.full.retry"
    static func fullAudioBounds(width: Double, scroll: Double = 0) -> Rect {
        let r = card(17, width: width, scroll: scroll)
        return Rect(r.x, r.y + 66, r.width, 108)
    }
    /// Reuse the production waveform renderer with one shared native track.
    /// Typed catalog intents bypass the production attachment playback owner.
    static func sharedAudioPreview(
        _ audio: UILibraryCompactAudioState, in rect: Rect, focused: String?,
        into list: inout DisplayList
    ) {
        let s = audio.sharedSnapshot, source = exampleAudio, first = list.hits.count
        let nativeFocus: String?
        switch focused {
        case sharedAudioPlayID: nativeFocus = source
        case sharedAudioSeekID: nativeFocus = "0\n" + source
        case sharedAudioRetryID: nativeFocus = MediaControlTarget(source, .audio).encoded
        default: nativeFocus = nil
        }
        UIMediaPreview.draw(
            kind: .audio, source: source,
            preview: MediaPreview(waveform: UILibraryCompactAudioState.peaks, duration: s.duration),
            position: MediaPlaybackPosition(
                source: source, time: s.time, duration: s.duration, playing: s.playing),
            failure: audio.mini.track.lastFailure, in: rect, at: audio.lastTime,
            focused: nativeFocus, into: &list)
        for index in first..<list.hits.count {
            switch list.hits[index].action {
            case .playAudio, .audioPlayback:
                list.hits[index].action = .choose
                list.hits[index].value = sharedAudioPlayID
                list.hits[index].keyboardID = sharedAudioPlayID
                list.hits[index].accessibility.label =
                    (s.playing ? "Pause " : "Play ") + "Night Drive"
            case .seekAudio:
                list.hits[index].action = .choose
                list.hits[index].value = String(s.time)
                list.hits[index].keyboardID = sharedAudioSeekID
                list.hits[index].slider = UISliderValue(
                    s.time, range: 0...max(0, s.duration), step: 2, snapsToStep: false)
                list.hits[index].accessibility.label = "Night Drive playback position"
            case .mediaRetry:
                list.hits[index].action = .choose
                list.hits[index].value = sharedAudioRetryID
                list.hits[index].keyboardID = sharedAudioRetryID
            default: break
            }
        }
    }
}
