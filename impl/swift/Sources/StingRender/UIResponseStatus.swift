import OneShotUI
import Foundation
import StingProtocol

/// Transcript status stays separate from the model's authored Markdown.
public struct ResponseStatus: Sendable {
    public enum Phase: String, Codable, Sendable {
        case complete, waiting, thinking, writing, failed, stopped, empty, offline
    }
    public let phase: Phase
    public init(_ node: ResourceNode) {
        let hasText = !node.content.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasOutput = !node.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch node.status {
        case .running: phase = hasText ? .writing : .thinking
        case .failed: phase = .failed
        case .cancelled: phase = .stopped
        case .offline: phase = .offline
        case .idle where !hasText && !hasOutput: phase = .waiting
        default:
            phase =
                !hasText && !hasOutput
                    && node.modelTurns?.contains(where: { !$0.toolCalls.isEmpty }) != true
                ? .empty : .complete
        }
    }
    public var label: String {
        switch phase {
        case .complete: return "Assistant"
        case .thinking: return "Assistant · Thinking"
        case .waiting: return "Assistant · Waiting"
        case .writing: return "Assistant · Writing"
        case .failed: return "Assistant · Failed"
        case .stopped: return "Assistant · Stopped"
        case .empty: return "Assistant · No reply"
        case .offline: return "Assistant · Offline"
        }
    }
    public var detail: String {
        switch phase {
        case .complete: return "Response complete."
        case .waiting: return "Waiting for the response to start."
        case .thinking: return "The assistant is preparing a response."
        case .writing: return "The assistant is writing. The response is still in progress."
        case .failed:
            return
                "The response could not be completed. Your request and any partial response are retained."
        case .stopped:
            return "The response was stopped. Your request and any partial response are retained."
        case .empty: return "No reply was returned. Your request is saved."
        case .offline: return "The assistant is offline. Your request is saved."
        }
    }
    public var running: Bool { phase == .thinking || phase == .writing }
    public var needsRecovery: Bool { [.failed, .stopped, .empty, .offline].contains(phase) }
    var ink: Ink {
        phase == .failed ? .danger : (phase == .empty || phase == .offline ? .warning : .muted)
    }
    var icon: IconName? {
        switch phase {
        case .complete: return nil
        case .thinking, .writing: return .spinner
        case .failed, .empty, .offline: return .warning
        case .stopped: return .stop
        case .waiting: return .process
        }
    }
}

public struct ResponseStatusRegion: Codable, Sendable {
    public var icon: Rect
    public var viewport: Rect
}

public enum UIResponseStatus {
    private static let inset = UISpacing.md.points
    private static let iconSide = 14.0
    private static let labelHeight = UISpacing.md.points
    private static let iconGap = UISpacing.sm.points
    public static let height = UISpacing.lg.points + labelHeight
    public static let recoveryHeight = UISpacing.xl.points
    public static func recovery(
        in rect: Rect, viewport: Rect, target: PaneControlTarget?, into list: inout DisplayList
    ) {
        guard let target else {
            list.text(
                "Your request is saved.", rect.x + inset, rect.y + UISpacing.sm.points,
                max(0, rect.width - 2 * inset),
                size: 10, ink: .muted)
            return
        }
        let button = Rect(rect.x + inset, rect.y + UISpacing.xs.points,
            min(150, max(0, rect.width - 2 * inset)), UISpacing.lg.points),
            first = list.hits.count
        UIControls.button(
            "Write a follow-up", in: button, action: .responseCompose, value: target.encoded,
            fillsBackground: false, into: &list)
        let visible = button.clipped(to: viewport).clipped(to: Rect(0, 0, list.width, list.height))
        if visible.width < 90 || visible.height < 24 {
            list.hits.removeSubrange(first...)
        } else {
            for index in first..<list.hits.count { list.hits[index].rect = visible }
        }
    }
    public static func labelRect(_ status: ResponseStatus, in rect: Rect) -> Rect {
        let leading = status.icon == nil ? inset : inset + iconSide + iconGap
        return Rect(
            rect.x + leading, rect.y + (rect.height - labelHeight) / 2,
            max(0, rect.width - leading - inset), labelHeight)
    }
    public static func draw(
        _ status: ResponseStatus, in rect: Rect, viewport: Rect, into list: inout DisplayList
    ) {
        let visible = rect.clipped(to: viewport).clipped(to: Rect(0, 0, list.width, list.height))
        guard visible.width > 0, visible.height > 0 else { return }
        list.commands.append(.clip(visible))
        defer { list.commands.append(.unclip) }
        if status.phase == .thinking { list.activityBackground(rect) }
        if let symbol = status.icon {
            let icon = Rect(rect.x + inset, rect.y + (rect.height - iconSide) / 2, iconSide, iconSide)
            let iconVisible = icon.clipped(to: visible)
            if status.running, iconVisible.width > 0, iconVisible.height > 0 {
                list.commands.append(.rotatedIcon(icon, symbol, .accent, 0))
                if list.responseStatuses == nil { list.responseStatuses = [] }
                list.responseStatuses?.append(ResponseStatusRegion(icon: icon, viewport: visible))
            } else if !status.running {
                list.commands.append(.icon(icon, symbol, status.ink))
            }
        }
        list.commands.append(
            .text(labelRect(status, in: rect), status.label, 11, status.ink, false))
        list.hits.append(
            HitRegion(visible, .feedbackStatus, status.detail, accessibility: .init(label: status.label)))
    }
}

/// Only visible running headers need a frame clock. No text is retyped and
/// status changes never animate or move the user's selection.
public enum ResponseStatusPainter {
    @discardableResult public static func apply(
        to list: inout DisplayList, at time: Double, reduceMotion: Bool = false
    ) -> Bool {
        let icons = Set(
            (list.responseStatuses ?? []).filter {
                let visible = $0.icon.clipped(to: $0.viewport).clipped(
                    to: Rect(0, 0, list.width, list.height))
                return visible.width > 0 && visible.height > 0
            }.map { IconKey($0.icon) })
        guard !icons.isEmpty else { return false }
        let angle = UILoadingIndicator.angle(at: time, reduceMotion: reduceMotion)
        var found = false
        for i in list.commands.indices {
            if case .rotatedIcon(let rect, .spinner, let ink, _) = list.commands[i],
                icons.contains(IconKey(rect))
            {
                list.commands[i] = .rotatedIcon(rect, .spinner, ink, angle)
                found = true
            }
        }
        return found && !reduceMotion
    }
    private struct IconKey: Hashable {
        let x, y, w, h: Double
        init(_ rect: Rect) {
            x = rect.x
            y = rect.y
            w = rect.width
            h = rect.height
        }
    }
}
