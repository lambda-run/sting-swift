import Foundation
import OneShotUI
import StingProtocol

public struct MeetingPlaybackRecording: Sendable, Equatable {
    public let id, path: String
    public let start: Double

    package init?(_ node: ResourceNode?, source: MeetingSource) {
        guard let node, node.meetingSource?.id == source.id, node.remoteFileSource == nil,
            case .artifact(let path) = node.content, path.hasPrefix("/"),
            let media = MediaContent(source: path), media.kind == .audio
        else { return nil }
        id = node.id
        self.path = path
        let start = source.audioStart ?? 0
        self.start = start.isFinite ? max(0, start) : 0
    }
}

public struct MeetingPlaybackTurn: Sendable {
    public let id: String
    public let start, end, y: Double
}

public struct MeetingPlaybackFollow: Sendable {
    public private(set) var isFollowing = true

    public init() {}

    public mutating func manualScroll(from previous: Double, to offset: Double, playhead: Double?) {
        guard abs(offset - previous) > 0.5 else { return }
        if isFollowing {
            isFollowing = false
        } else if let playhead, abs(previous - playhead) > 2, abs(offset - playhead) <= 2 {
            snapBack()
        }
    }

    public mutating func snapBack() { isFollowing = true }
}

public struct MeetingPlaybackDisplay: Sendable {
    public var activeTurn: String?
    public var hasPlayhead: Bool
    public var isFollowing: Bool

    public init(activeTurn: String? = nil, hasPlayhead: Bool = false, isFollowing: Bool = true) {
        self.activeTurn = activeTurn
        self.hasPlayhead = hasPlayhead
        self.isFollowing = isFollowing
    }
}

/// The desktop capture owner supplies transient state. A persisted meeting
/// projection cannot prove that this process still owns a microphone.
public enum MeetingCaptureDisplay: Sendable {
    case starting
    case recording(levels: [Float], transcriptionDelayed: Bool = false)
    case saving
    case interrupted
    case saved

    var permitsPlayback: Bool {
        switch self {
        case .saved, .interrupted: true
        case .starting, .recording, .saving: false
        }
    }
}

package enum MeetingRecordingAction: String, Codable {
    case stop, resume

    package static func resolve(
        capture: MeetingCaptureDisplay?, source: MeetingSource, hasRecording: Bool
    ) -> Self? {
        switch capture {
        case .recording: return .stop
        case .starting, .saving: return nil
        case .interrupted, .saved, nil:
            if source.historyPath != nil { return .resume }
            return !hasRecording && UUID(uuidString: source.id) != nil ? .resume : nil
        }
    }

    var title: String {
        switch self {
        case .stop: "Stop"
        case .resume: "Resume"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .stop: "Stop recording"
        case .resume: "Resume recording"
        }
    }

    var width: Double {
        switch self {
        case .stop: 54
        case .resume: 78
        }
    }
}

package struct MeetingRecordingTarget: ControlTargetValue {
    package let rootID: String
    package let action: MeetingRecordingAction
}

enum MeetingTranscriptPresentation {
    private static let speakerColors: [Ink] = [.accent, .syntaxNumber, .success, .syntaxString]
    static let maximumWidth = 760.0

    static func column(_ rect: Rect) -> Rect {
        let width = min(maximumWidth, max(0, rect.width))
        return Rect(rect.x + (rect.width - width) / 2, rect.y, width, rect.height)
    }

    static func speakerInk(_ id: Int) -> Ink { speakerColors[Int(id.magnitude % UInt(speakerColors.count))] }

    static func speakerRuns(_ participant: MessageParticipant, active: Bool) -> [StyledTextRun] {
        let name = participant.name + (participant.isSuggested ? "?" : "")
        return [StyledTextRun(name, active ? .accent : .text, style: .init(bold: true)),
                StyledTextRun(String(participant.label.dropFirst(name.count)), .muted)]
    }

    static func drawSpeaker(
        _ participant: MessageParticipant, node: ResourceNode, active: Bool, seekable: Bool,
        in header: Rect, viewport: Rect, textOffset: Int, into list: inout DisplayList
    ) -> SelectableLine? {
        let hasRename = node.meetingSource?.historyPath != nil && header.width >= 224
        let y = header.y + 5
        let label = Rect(header.x + 28, y, max(0, header.width - (hasRename ? 100 : 40)), 20)
        list.commands.append(.ellipse(Rect(header.x + 12, y + 7, 6, 6), speakerInk(participant.id).opacity(0.8)))
        let runs = speakerRuns(participant, active: active)
        list.commands.append(.styledText(label, runs, 12, false))
        if hasRename || (!seekable && node.meetingSource?.historyPath != nil) {
            let button = Rect(header.x + header.width - 66, y, 54, 20)
            if hasRename { list.commands.append(.rightText(button, "Rename", 10, .muted, false)) }
            let hit = (hasRename ? button : label).clipped(to: viewport)
            if hit.width > 0, hit.height > 0 {
                var rename = HitRegion(hit, .meetingRenameSpeaker, node.id,
                    accessibility: .init(label: "Rename " + participant.name))
                rename.keyboardID = "meeting.speaker." + node.id
                list.hits.append(rename)
            }
        }
        let visible = label.clipped(to: viewport)
        guard visible.width > 0, visible.height > 0 else { return nil }
        return .init(rect: label, text: participant.label, start: textOffset, size: 12, mono: false, runs: runs)
    }

    static func dimPlaceholder(in commands: inout [DrawCommand], from start: Int) {
        for index in start..<commands.count {
            guard case .styledText(let rect, let runs, let size, let mono) = commands[index] else { continue }
            commands[index] = .styledText(rect, runs.map { StyledTextRun($0.text, .muted, style: $0.style) }, size, mono)
        }
    }

    static func placeholder(for node: ResourceNode, rootID: String) -> String? {
        if node.participant != nil {
            if node.content.text == "Transcript pending for this turn." { return "Transcribing…" }
            if node.content.text == "No words recognized in this turn." { return "No speech recognized" }
        }
        return node.id == rootID + ":pending" && node.content.text == "No transcript yet."
            ? "Waiting for speech…" : nil
    }

    /// Diagnostics remain available on the generated status resource.
    static func statusWarning(_ status: String) -> String? {
        let first = status.components(separatedBy: "\n\n").first ?? ""
        let routine = ["Recording live", "Recording saved", "Speaker transcript", "Speaker analysis incomplete"]
        guard !first.isEmpty, !routine.contains(where: { first.hasPrefix($0) }) else { return nil }
        return first.count > 160 ? String(first.prefix(159)) + "…" : first
    }
}

enum MeetingPlaybackHeader {
    static func height(in rect: Rect, hasRecording: Bool) -> Double {
        guard rect.width >= 116, rect.height >= 64 else { return 0 }
        if !hasRecording { return 48 }
        return MeetingTranscriptPresentation.column(rect).width >= 540 || rect.height < 118 ? 58 : 90
    }

    static func draw(
        _ source: MeetingSource, rootID: String, recording: MeetingPlaybackRecording?,
        display: MeetingPlaybackDisplay, capture: MeetingCaptureDisplay?, paneID: String,
        in rect: Rect, into list: inout DisplayList
    ) {
        let capture = capture ?? (source.historyPath == nil ? .interrupted : .saved)
        let action = MeetingRecordingAction.resolve(
            capture: capture, source: source, hasRecording: recording != nil)
        let label: String, levels: [Float]?
        let dot: Ink?
        switch capture {
        case .starting:
            (label, levels, dot) = ("Connecting microphone…", nil, .muted)
        case .recording(let liveLevels, let delayed):
            (label, levels, dot) = (
                delayed ? "Recording · transcript delayed" : "Recording", liveLevels, .danger)
        case .saving:
            (label, levels, dot) = ("Saving recording…", nil, .muted)
        case .interrupted:
            (label, levels, dot) = ("Recording ended unexpectedly", nil, .warning)
        case .saved:
            (label, levels, dot) = ("Meeting saved", nil, nil)
        }
        let height = height(in: rect, hasRecording: recording != nil)
        guard height > 0 else { return }
        let column = MeetingTranscriptPresentation.column(rect)
        let bar = Rect(column.x + 10, rect.y + 4, column.width - 20, height - 8)
        list.commands.append(.rounded(bar, 9, .raised.opacity(0.65)))
        list.commands.append(.roundedStroke(bar, 9, 1, .line.opacity(0.75)))
        let compact = height <= 58
        let follow = capture.permitsPlayback && display.hasPlayhead && !display.isFollowing && bar.width >= 230
        let actionWidth = action.map { min($0.width, bar.width - 16) } ?? 0
        let followWidth = follow ? 86.0 : 0
        let actionX = bar.x + bar.width - 8 - actionWidth
        let actionY = compact ? bar.y + (bar.height - 28) / 2 : bar.y + bar.height - 31
        let followX = actionX - (follow ? followWidth + 6 : 0)
        if let action {
            let target = MeetingRecordingTarget(rootID: rootID, action: action)
            UIControls.button(action.title, in: Rect(actionX, actionY, actionWidth, 28), variant: .secondary,
                action: .meetingRecording, value: target.encoded,
                accessibilityLabel: action.accessibilityLabel, into: &list)
        }
        if follow {
            UIControls.button("Follow", in: Rect(followX, actionY, followWidth, 28), variant: .secondary,
                action: .meetingFollow, value: PaneControlTarget(paneID, rootID).encoded,
                accessibilityLabel: "Follow playback and scroll to the current speaker", into: &list)
        }
        let player = Rect(bar.x + 4, bar.y + 1,
            compact ? max(0, followX - bar.x - 14) : bar.width - 8, 48)
        if capture.permitsPlayback, let recording, player.width >= 44 {
            list.commands.append(.mediaPreview(player, recording.path, .audio))
            list.hits.append(HitRegion(UIAudioLayout(in: player).play, .audioPlayback, recording.id))
            if list.inlineMedia == nil { list.inlineMedia = [] }
            list.inlineMedia?.append(.init(id: paneID + ":" + recording.id, source: recording.path,
                rect: player, viewport: rect, kind: .audio, resourceID: recording.id))
        } else {
            let center = bar.y + bar.height / 2
            let left = bar.x + 12
            if let dot { list.commands.append(.ellipse(Rect(left, center - 3, 6, 6), dot)) }
            let labelX = left + (dot == nil ? 0 : 14)
            let meterOffset = label == "Recording" ? 90.0 : 184
            let showMeter = levels != nil && followX - labelX >= meterOffset + 50
            let labelWidth = showMeter ? meterOffset : max(0, followX - labelX - 6)
            if labelWidth >= 32 {
                list.text(label, labelX, center - 8, labelWidth, size: 12, ink: dot == nil ? .muted : .text)
            }
            if showMeter, let levels { drawMeter(levels, x: labelX + meterOffset, center: center, into: &list) }
        }
    }

    private static func drawMeter(_ levels: [Float], x: Double, center: Double, into list: inout DisplayList) {
        let recent = levels.suffix(8).map { $0.isFinite ? max(0, min(1, Double($0))) : 0 }
        guard recent.contains(where: { $0 >= 0.045 }) else {
            list.commands.append(.rounded(Rect(x, center - 1, 44, 2), 1, .muted.opacity(0.38)))
            return
        }
        for (index, level) in recent.enumerated() where level >= 0.02 {
            let height = max(2, 19 * level)
            list.commands.append(.rounded(Rect(x + Double(index) * 6, center - height / 2, 3, height),
                1.5, .accent.opacity(0.8)))
        }
    }
}
