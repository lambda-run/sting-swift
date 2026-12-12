import Foundation
import OneShotUI

public enum MeetingOverlay: Sendable, Equatable {
    case connecting
    case recording(lines: [String], canOpenTranscript: Bool, delayed: Bool)
    case saving
    case saved

    static let width = 408.0
    static let inset = 16.0
    static let captionSize = 15.0

    public var size: Rect {
        if case .recording = self { return Rect(0, 0, Self.width, 86) }
        return Rect(0, 0, Self.width, 46)
    }

    /// Bound layout work and keep the most recent readable words in view.
    public static func captionLines(_ transcript: String) -> [String] {
        let tail = transcript.suffix(320)
        let text = tail.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return [] }
        let chunks = TextTypography.chunks(text, width: width - 2 * inset,
            size: captionSize, mono: false)
        return chunks.suffix(2).map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func draw(elapsedSeconds: Double?) -> DisplayList {
        let width = Self.width, inset = Self.inset
        var list = DisplayList(width: width, height: size.height)
        WorkspaceSurface.window(size, into: &list)
        let buttonY = 9.0
        switch self {
        case .connecting:
            UILoadingIndicator.draw(in: Rect(inset, 17, 12, 12), into: &list)
            list.text("Connecting microphone…", 38, 15, 240, size: 12)
            UIControls.button("Stop", in: Rect(width - 68, buttonY, 52, 28), variant: .ghost,
                action: .send, accessibilityLabel: "Stop recording", into: &list)
        case .recording(let lines, let canOpenTranscript, let delayed):
            list.commands.append(.ellipse(Rect(inset + 2, 19, 7, 7), .danger))
            let status = delayed ? "Transcript delayed" : "Recording"
            list.text(status, 32, 15, delayed ? 114 : 66, size: 12, ink: delayed ? .warning : .text)
            if let elapsedSeconds {
                list.text(VoiceRecordingClock.text(elapsedSeconds), delayed ? 150 : 104,
                    15, 58, size: 11, ink: .muted, mono: true)
            }
            UIControls.button("Open transcript", in: Rect(width - 190, buttonY, 116, 28),
                variant: .ghost, state: canOpenTranscript ? .normal : .disabled,
                action: .meetingOpenTranscript, into: &list)
            UIControls.button("Stop", in: Rect(width - 68, buttonY, 52, 28), variant: .secondary,
                action: .send, accessibilityLabel: "Stop recording", into: &list)
            if lines.isEmpty {
                list.text(delayed ? "Audio is still recording." : "Waiting for speech…",
                    inset, 46, width - 2 * inset, size: Self.captionSize, ink: .muted)
            } else {
                for (index, line) in lines.suffix(2).enumerated() {
                    list.text(line, inset, 40 + Double(index) * 20, width - 2 * inset,
                        size: Self.captionSize, ink: .text)
                }
            }
        case .saving:
            UILoadingIndicator.draw(in: Rect(inset, 17, 12, 12), into: &list)
            list.text("Saving meeting…", 38, 15, 240, size: 12)
        case .saved:
            list.commands.append(.icon(Rect(inset, 16, 14, 14), .check, .success))
            list.text("Meeting saved", 38, 15, 136, size: 12)
            UIControls.button("Open transcript", in: Rect(width - 161, buttonY, 116, 28),
                variant: .secondary, action: .meetingOpenTranscript, into: &list)
            let close = Rect(width - 41, buttonY, 26, 28)
            list.commands.append(.icon(Rect(close.x + 7, close.y + 8, 12, 12), .close, .muted))
            list.hits.append(HitRegion(close, .cancel, accessibility: .init(label: "Dismiss meeting notification")))
        }
        return list
    }
}
