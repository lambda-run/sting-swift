import OneShotUI
import Foundation
import CoreText

private enum VoiceCopy {
    static let permission = "Microphone permission needed"
    static let request = "Request Access"
    static let settings = "Open Settings"
    static let waiting = "Waiting for macOS permission"
    static let waitingDetail = "Respond to the system microphone prompt."
    static let denied = "Microphone access is off"
    static let deniedDetail = "Enable Sting in Privacy & Security → Microphone."
    static let restricted = "Microphone access is restricted"
    static let restrictedDetail = "Check the restrictions set on this Mac."
    static let inputSettings = "Input settings"
}

public enum DictationTypingAccess: Equatable, Sendable {
    case accessibilityRequired, eventPostingBlocked, ready

    public init(accessibilityGranted: Bool, eventPostingGranted: Bool) {
        if !accessibilityGranted { self = .accessibilityRequired }
        else if !eventPostingGranted { self = .eventPostingBlocked }
        else { self = .ready }
    }
}

public enum VoiceOverlayState: Sendable {
    case meeting(MeetingOverlay)
    case connecting(String?)
    case listening([Float])
    case transcript(String, [Float])
    case cleaning(original: String, partial: String, progress: Double)
    case working(String)
    case message(String)
    case permission
    case permissionPending, permissionDenied, permissionRestricted
    case accessibilityPermission(DictationTypingAccess, draftKept: Bool = false)
    case inputProblem(String, String)
    public var size: Rect {
        switch self {
        case .meeting(let overlay): return overlay.size
        case .connecting, .listening: return Rect(0, 0, 400, 88)
        case .transcript(let text, _):
            return Rect(0, 0, 400, 88 + Double(VoiceTranscriptLines.make(text).count) * 18)
        case .cleaning(let original, let partial, _):
            return Rect(
                0, 0, 400,
                88 + Double(
                    max(
                        1,
                        max(
                            VoiceTranscriptLines.make(original).count,
                            VoiceTranscriptLines.make(partial).count))) * 18)
        case .permission, .permissionPending, .permissionDenied, .permissionRestricted,
            .accessibilityPermission:
            return Rect(0, 0, 420, 164)
        case .inputProblem(_, let message):
            return Rect(
                0, 0, 400,
                124 + 16
                    * Double(
                        min(3, max(1, MarkdownRenderer.wrap(message, width: 360, size: 12).count))))
        case .message(let text):
            return Rect(
                0, 0, 380,
                max(
                    104,
                    68 + Double(min(3, MarkdownRenderer.wrap(text, width: 300, size: 12).count))
                        * 18))
        default: return Rect(0, 0, 380, 104)
        }
    }
}

private enum VoiceOverlayMetrics {
    static let inset = 20.0
    static let headingSize = 13.0
    static let detailSize = 12.0
    static let actionHeight = 36.0
}

public struct VoiceOverlayLayout: Sendable {
    public init() {}

    public func draw(
        _ state: VoiceOverlayState, inputName: String? = nil, elapsedSeconds: Double? = nil,
        textFlash: UITextChangeFlash? = nil, time: Double = 0,
        transcriptInk: Ink = .muted, accentInk: Ink = .accent
    ) -> DisplayList {
        let size = state.size, width = size.width, height = size.height
        var list = DisplayList(width: width, height: height)
        WorkspaceSurface.window(size, into: &list)
        switch state {
        case .meeting(let overlay): return overlay.draw(elapsedSeconds: elapsedSeconds)
        case .connecting(let name):
            UILoadingIndicator.draw(in: Rect(20, height - 65, 14, 14), ink: .accent, into: &list)
            list.text("Waiting for microphone…", 42, height - 67, width - 62, size: 11, ink: .muted)
            microphoneLabel(name, in: size, connecting: true, into: &list)
        case .listening(let levels):
            microphoneLabel(inputName, in: size, elapsedSeconds: elapsedSeconds, into: &list)
            VoiceWaveform.draw(levels, in: Rect(20, height - 68, width - 40, 24), into: &list)
        case .transcript(let text, let levels):
            microphoneLabel(inputName, in: size, elapsedSeconds: elapsedSeconds, into: &list)
            transcript(text, flash: textFlash, time: time, base: transcriptInk,
                       accent: accentInk, into: &list)
            VoiceWaveform.draw(levels, in: Rect(20, height - 68, width - 40, 24), into: &list)
        case .cleaning(let original, let partial, let progress):
            transcript(partial.isEmpty ? original : partial, flash: textFlash, time: time,
                       base: transcriptInk, accent: accentInk, into: &list)
            let fraction = progress.isFinite ? min(1, max(0, progress)) : 0
            if fraction < 1 {
                UILoadingIndicator.draw(
                    in: Rect(20, height - 45, 12, 12), ink: .accent, into: &list)
            } else {
                list.commands.append(.icon(Rect(20, height - 45, 12, 12), .check, .muted))
            }
            let status =
                fraction >= 1
                ? "Cleanup complete" : (partial.isEmpty ? "Preparing cleanup…" : "Cleaning up…")
            list.text(status, 40, height - 46, width - 130, size: 11, ink: .muted)
            list.commands.append(
                .rightText(
                    Rect(width - 100, height - 46, 80, 18),
                    fraction < 1 ? "~\(Int(fraction*100))%" : "100%", 11, .muted, false))
            let track = Rect(20, height - 22, width - 40, 3)
            list.commands.append(.rounded(track, 1.5, .raised))
            if fraction > 0 {
                list.commands.append(
                    .rounded(
                        Rect(track.x, track.y, track.width * fraction, track.height), 1.5, .accent))
            }
        case .working(let title):
            heading(
                title.isEmpty ? "Transcribing…" : title, width: width, loading: true, into: &list)
            detail("Your words stay on this Mac.", width: width, into: &list)
        case .message(let title):
            heading("Dictation", width: width, into: &list)
            detail(title, width: width, into: &list)
        case .permission:
            heading("Use your microphone", width: width, into: &list)
            detail(
                "Hold ⌃⌥ to speak. Your voice is transcribed on this Mac.", width: width,
                into: &list)
            footer(
                primary: ("Enable microphone", .microphoneRequest),
                secondary: ("Open Settings", .microphoneSettings), in: size, into: &list)
        case .permissionPending:
            heading(VoiceCopy.waiting, width: width, into: &list)
            detail(VoiceCopy.waitingDetail, width: width, into: &list)
            footer(primary: nil, secondary: ("Cancel", .cancel), in: size, into: &list)
        case .permissionDenied:
            heading(VoiceCopy.denied, width: width, into: &list)
            detail(VoiceCopy.deniedDetail, width: width, into: &list)
            footer(
                primary: (VoiceCopy.settings, .microphoneSettings), secondary: ("Not now", .cancel),
                in: size, into: &list)
        case .permissionRestricted:
            heading(VoiceCopy.restricted, width: width, into: &list)
            detail(VoiceCopy.restrictedDetail, width: width, into: &list)
            footer(primary: nil, secondary: ("Close", .cancel), in: size, into: &list)
        case .accessibilityPermission(let access, let draftKept):
            let title: String
            var message: String
            switch access {
            case .accessibilityRequired:
                title = "Accessibility access is off"
                message = "Enable Sting in System Settings → Privacy & Security → Accessibility."
            case .eventPostingBlocked:
                title = "macOS is blocking typing events"
                message = "Accessibility is on. Check Sting’s access in System Settings, then try again."
            case .ready:
                title = "Typing access is on"
                message = "Focus an editable field in the other app before dictating."
            }
            if draftKept { message += " Your dictation is in a Sting draft." }
            heading(title, width: width, into: &list)
            detail(message, width: width, into: &list)
            let status = title + ". " + message
            list.hits.append(HitRegion(Rect(60, 16, width - 120, 88), .feedbackStatus,
                status, accessibility: .init(label: status, role: .staticText)))
            footer(
                primary: (VoiceCopy.settings, .accessibilitySettings),
                secondary: ("Check Access", .accessibilityCheck), in: size, into: &list)
        case .inputProblem(let title, let message):
            list.text(title, 20, 16, width - 72, size: 13)
            let close = Rect(width - 52, 8, 40, 40)
            list.commands.append(.icon(Rect(close.x + 12, close.y + 12, 16, 16), .close, .muted))
            list.hits.append(HitRegion(close, .cancel))
            for (index, line) in MarkdownRenderer.wrap(message, width: width - 40, size: 12).prefix(
                3
            ).enumerated() {
                list.text(line, 20, 42 + Double(index) * 16, width - 40, size: 12, ink: .muted)
            }
            var device = inputName ?? "Microphone"
            if let suffix = device.range(
                of: " microphone", options: [.caseInsensitive, .anchored, .backwards])
            {
                device.removeSubrange(suffix)
            }
            list.commands.append(.icon(Rect(20, height - 76, 12, 12), .microphone, .muted))
            list.text(device, 40, height - 77, width - 60, size: 11, ink: .muted)
            footer(
                primary: ("Try again", .microphoneRetry),
                secondary: ("Input settings", .microphoneInput), in: size, into: &list)
        }
        return list
    }
    private func transcript(
        _ text: String, flash: UITextChangeFlash?, time: Double, base: Ink, accent: Ink,
        into list: inout DisplayList
    ) {
        for (index, range) in VoiceTranscriptLines.ranges(text).enumerated() {
            if let flash, flash.text == text {
                let runs = flash.runs(in: range, at: time, base: base, accent: accent)
                list.commands.append(.styledText(
                    Rect(20, 16 + Double(index) * 18, list.width - 40, 12 * 1.6), runs, 12, false))
            } else {
                list.text((text as NSString).substring(with: range),
                          20, 16 + Double(index) * 18, list.width - 40, size: 12, ink: base)
            }
        }
    }
    private func microphoneLabel(
        _ name: String?, in size: Rect, connecting: Bool = false, elapsedSeconds: Double? = nil,
        into list: inout DisplayList
    ) {
        var label = name ?? "Connecting…"
        if let suffix = label.range(
            of: " microphone", options: [.caseInsensitive, .anchored, .backwards])
        {
            label.removeSubrange(suffix)
        }
        if connecting {
            UILoadingIndicator.draw(in: Rect(20, size.height - 30, 12, 12), into: &list)
            label = name == nil ? "Connecting…" : "Connecting to \(label)…"
        } else {
            list.commands.append(.icon(Rect(20, size.height - 30, 12, 12), .microphone, .muted))
        }
        list.text(
            label, 40, size.height - 31, size.width - (elapsedSeconds == nil ? 60 : 126), size: 11,
            ink: .muted)
        if let elapsedSeconds {
            list.commands.append(
                .rightText(
                    Rect(size.width - 86, size.height - 31, 66, 18),
                    VoiceRecordingClock.text(elapsedSeconds), 11, .muted, true))
        }
    }
    private func heading(
        _ title: String, width: Double, loading: Bool = false, into list: inout DisplayList
    ) {
        let close = Rect(width - 52, 8, 40, 40)
        list.commands.append(.rounded(Rect(16, 12, 32, 32), 10, .selected))
        if loading {
            UILoadingIndicator.draw(in: Rect(24, 20, 16, 16), ink: .accent, into: &list)
        } else {
            list.commands.append(.icon(Rect(24, 20, 16, 16), .microphone, .accent))
        }
        list.text(title, 60, 18, max(0, close.x - 68), size: VoiceOverlayMetrics.headingSize)
        list.commands.append(.icon(Rect(close.x + 12, close.y + 12, 16, 16), .close, .muted))
        list.hits.append(HitRegion(close, .cancel, accessibility: .init(label: "Close")))
    }
    private func detail(_ text: String, width: Double, into list: inout DisplayList) {
        let lines = MarkdownRenderer.wrap(
            text, width: width - 80, size: VoiceOverlayMetrics.detailSize)
        for (index, line) in lines.prefix(3).enumerated() {
            list.text(
                line, 60, 48 + Double(index) * 18, width - 80, size: VoiceOverlayMetrics.detailSize,
                ink: .muted)
        }
    }
    private func footer(
        primary: (String, HitAction)?, secondary: (String, HitAction)?, in size: Rect,
        into list: inout DisplayList
    ) {
        let y = size.height - VoiceOverlayMetrics.inset - VoiceOverlayMetrics.actionHeight
        let primaryWidth = primary.map { min(172, max(132, Double($0.0.count) * 7 + 28)) } ?? 0
        if let primary {
            button(
                primary.0, primary.1, Rect(size.width - 20 - primaryWidth, y, primaryWidth, 36),
                primary: true, into: &list)
        }
        if let secondary {
            let width = secondary.0.count > 10 ? 124.0 : 94.0
            let right = primary == nil ? size.width - 20 : size.width - 30 - primaryWidth
            button(
                secondary.0, secondary.1, Rect(right - width, y, width, 36), primary: false,
                into: &list)
        }
    }
    private func button(
        _ title: String, _ action: HitAction, _ rect: Rect, primary: Bool,
        into list: inout DisplayList
    ) {
        UIControls.button(
            title, in: rect, variant: primary ? .primary : .secondary, action: action, into: &list)
    }
}

public enum VoiceRecordingClock {
    public static func text(_ seconds: Double) -> String {
        let total = seconds.isFinite ? Int(min(359999, max(0, seconds))) : 0
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Shared by the compact external overlay and the composer's inline recording area.
public enum VoiceWaveform {
    public static func draw(_ levels: [Float], in rect: Rect, into list: inout DisplayList) {
        guard rect.width >= 6, rect.height > 0 else { return }
        let count = max(1, Int(rect.width / 6)), values = Array(levels.suffix(count))
        let start = rect.x + (rect.width - Double(count - 1) * 6 - 2.5) / 2
        for i in 0..<count {
            let index = i - (count - values.count)
            let value =
                index >= 0 && values[index].isFinite ? max(0, min(1, Double(values[index]))) : 0
            let height = max(2, value * min(24, rect.height))
            list.commands.append(
                .rounded(
                    Rect(start + Double(i) * 6, rect.y + rect.height / 2 - height / 2, 2.5, height),
                    1.25, .accent))
        }
    }
}

private enum VoiceTranscriptLines {
    static func make(_ text: String) -> [String] {
        ranges(text).map { (text as NSString).substring(with: $0) }
    }
    static func ranges(_ text: String) -> [NSRange] {
        let font = CTFontCreateUIFontForLanguage(.system, 12, nil)!
        let value = NSAttributedString(
            string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        )
        let typesetter = CTTypesetterCreateWithAttributedString(value)
        let source = text as NSString
        var offset = 0, lines: [NSRange] = []
        while offset < source.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, offset, 360))
            let range = NSRange(location: offset, length: count)
            let trimmed = source.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            lines.append(trimmed.isEmpty ? NSRange(location: offset, length: 0)
                         : source.range(of: trimmed, options: [], range: range))
            offset += count
        }
        return Array(lines.suffix(8))
    }
}
