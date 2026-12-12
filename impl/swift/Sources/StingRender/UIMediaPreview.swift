import OneShotUI
import Foundation

public struct MediaControlTarget: ControlTargetValue, Sendable, Equatable {
    public let source: String
    public let kind: MediaPreviewKind
    public init(_ source: String, _ kind: MediaPreviewKind) {
        self.source = source
        self.kind = kind
    }

}
public struct MediaPlaybackPosition: Sendable {
    public let source: String
    public let time, duration: Double
    public let playing: Bool
    public init(source: String, time: Double, duration: Double, playing: Bool) {
        self.source = source
        self.time = time
        self.duration = duration
        self.playing = playing
    }
}
public struct UIAudioLayout: Sendable {
    public let play, waveform, label, reload: Rect
    public init(in rect: Rect) {
        let side = min(36, max(0, rect.height - 8))
        play = Rect(rect.x + 4, rect.y + 4, side, side)
        let canReload = rect.width >= 260 && rect.height >= 40
        reload =
            canReload
            ? Rect(rect.x + rect.width - 36, rect.y + 4, 32, 32) : Rect(rect.x, rect.y, 0, 0)
        let x = play.x + side + 12, width = max(0, rect.x + rect.width - x - (canReload ? 44 : 4))
        waveform = Rect(x, rect.y + 4, width, min(28, max(0, rect.height - 22)))
        label = Rect(x, rect.y + 34, width, rect.height >= 48 ? 14 : 0)
    }
}

/// Media states share buttons, status copy and waveform geometry across inline
/// attachments, resource previews and the component gallery.
public enum UIMediaPreview {
    /// The same position produces the same icon scale when a toggle reverses.
    public static func playIconProgress(_ position: Double) -> Double {
        let value = position.isFinite ? min(1, max(0, position)) : 0
        return 1 - 0.22 * sin(Double.pi * value)
    }
    public static func draw(
        kind: MediaPreviewKind, source: String, preview: MediaPreview?,
        position: MediaPlaybackPosition? = nil,
        resourceID: String? = nil, videoID: String? = nil, failure: String? = nil, in rect: Rect,
        at time: Double = 0,
        reduceMotion: Bool = false, focused: String? = nil, iconProgress: Double = 1,
        into list: inout DisplayList
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let target = MediaControlTarget(source, kind).encoded
        let title = URL(fileURLWithPath: source).lastPathComponent
        if let failure = failure
            ?? (preview?.unavailable == true
                ? (preview?.error ?? "This file could not be read. Check the file and try again.")
                : nil)
        {
            if rect.height < 100 {
                let button = Rect(
                    rect.x + max(0, rect.width - 84), rect.y + max(0, (rect.height - 32) / 2),
                    min(80, rect.width), 32)
                list.text(
                    kind == .audio ? "Audio unavailable" : "Video unavailable", rect.x + 4,
                    rect.y + 7, max(0, rect.width - 96), size: 11, ink: .muted)
                list.hits.append(
                    HitRegion(
                        Rect(rect.x, rect.y, max(0, rect.width - 88), rect.height), .feedbackStatus,
                        failure, accessibility: .init(label: "Media unavailable")))
                if rect.height >= 36, rect.width >= 100 {
                    UIControls.button(
                        "Retry", in: button, state: focused == target ? .focused : .normal,
                        action: .mediaRetry, value: target,
                        accessibilityLabel: "Retry " + kind.rawValue + ", " + title,
                        fillsBackground: false, into: &list)
                }
            } else {
                UIContentState.draw(
                    kind == .audio ? "Couldn’t open audio" : "Couldn’t open video", detail: failure,
                    kind: .failure, in: rect,
                    action: .init("Try again", .mediaRetry, value: target),
                    focused: focused == target, into: &list)
            }
            return
        }
        guard let preview else {
            if rect.height < 100 {
                UIControls.inlineFeedback(
                    kind == .audio ? "Loading audio…" : "Loading video…", loading: true, at: time,
                    reduceMotion: reduceMotion, in: rect, into: &list)
            } else {
                UIContentState.draw(
                    kind == .audio ? "Loading audio…" : "Loading video…",
                    detail: "Preparing a media preview.", kind: .loading, in: rect, at: time,
                    reduceMotion: reduceMotion, into: &list)
            }
            return
        }
        switch kind {
        case .audio:
            let layout = UIAudioLayout(in: rect),
                current = position?.source == source ? position : nil
            let duration = max(0, preview.duration.isFinite ? preview.duration : 0),
                elapsed = min(duration, max(0, current?.time.isFinite == true ? current!.time : 0))
            let playing = current?.playing == true
            let value = resourceID ?? source,
                action: HitAction = resourceID == nil ? .playAudio : .audioPlayback
            UIControls.button(
                "", in: layout.play, variant: .ghost, state: focused == value ? .focused : .normal,
                icon: playing ? .pause : .play,
                iconProgress: iconProgress, action: action, value: value,
                accessibilityLabel: (playing ? "Pause audio, " : "Play audio, ") + title,
                into: &list)
            if layout.waveform.width >= 24, layout.waveform.height >= 8 {
                AudioWaveform.draw(
                    samples: preview.waveform, progress: duration > 0 ? elapsed / duration : 0,
                    in: layout.waveform, source: source, into: &list)
                if focused?.hasSuffix("\n" + source) == true {
                    UIControls.focus(layout.waveform, state: .focused, into: &list)
                }
                let index = list.hits.count - 1
                list.hits[index].accessibility.label =
                    "Audio position, \(title), \(MediaPreview.time(elapsed)) of \(MediaPreview.time(duration))"
                if layout.label.height > 0 {
                    list.text(
                        "\(MediaPreview.time(elapsed)) / \(MediaPreview.time(duration))",
                        layout.label.x, layout.label.y, layout.label.width, size: 10, ink: .muted,
                        mono: true)
                }
            }
            if layout.reload.width > 0 {
                UIControls.button(
                    "", in: layout.reload, variant: .ghost,
                    state: focused == target ? .focused : .normal, icon: .refresh,
                    action: .mediaRetry, value: target,
                    accessibilityLabel: "Reload audio, " + title, into: &list)
            }
        case .video:
            let poster =
                preview.aspectRatio.flatMap {
                    $0.isFinite && $0 > 0 ? rect.fitting(aspectRatio: $0) : nil
                } ?? rect
            list.commands.append(.clipRounded(poster, 8))
            if let path = preview.posterPath {
                list.commands.append(.image(poster, path))
            } else {
                list.commands.append(.fill(poster, .raised))
            }
            list.commands.append(.unclip)
            // A very thin poster still needs a usable playback target.
            let rect = poster.width >= 60 && poster.height >= 60 ? poster : rect
            let side = min(46, rect.width, rect.height),
                play = Rect(
                    rect.x + (rect.width - side) / 2, rect.y + (rect.height - side) / 2, side, side)
            list.commands.append(.rounded(play, side / 2, Ink(0, 0, 0, 0.55)))
            list.commands.append(.icon(play.inset(max(6, side * 0.28)), .play, Ink(1, 1, 1)))
            if side >= 28 {
                list.hits.append(
                    HitRegion(
                        play, .playVideo, videoID ?? source,
                        accessibility: .init(label: "Play video, " + title)))
                if focused == (videoID ?? source) {
                    UIControls.focus(play, state: .focused, into: &list)
                }
            }
            if rect.width >= 140, rect.height >= 90 {
                let reload = Rect(rect.x + rect.width - 38, rect.y + 6, 32, 32)
                list.commands.append(.rounded(reload, 8, Ink(0, 0, 0, 0.55)))
                list.commands.append(.icon(reload.inset(9), .refresh, Ink(1, 1, 1)))
                list.hits.append(
                    HitRegion(
                        reload, .mediaRetry, target,
                        accessibility: .init(label: "Reload video preview, " + title)))
                if focused == target { UIControls.focus(reload, state: .focused, into: &list) }
                if preview.duration.isFinite, preview.duration > 0 {
                    let badge = Rect(rect.x + rect.width - 66, rect.y + rect.height - 28, 58, 20)
                    list.commands.append(.rounded(badge, 5, Ink(0, 0, 0, 0.65)))
                    list.commands.append(
                        .centerText(
                            badge, MediaPreview.time(preview.duration), 10, Ink(1, 1, 1), true))
                }
            }
        }
    }
}
