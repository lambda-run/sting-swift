import OneShotUI
import Foundation

/// Empty conversations and command sessions share the pane state geometry.
/// The pane supplies a typed destination; standalone previews have no action.
public enum UISessionState {
    public enum Kind: Sendable { case conversation, shell }
    public static func draw(
        _ kind: Kind = .conversation, in rect: Rect, owner: PaneControlTarget? = nil,
        focused: Bool = false, into list: inout DisplayList
    ) {
        let firstHit = list.hits.count
        defer {
            list.clipHits(from: firstHit, to: rect) { hit in
                hit.action == .sessionCompose ? (24, 24) : (1, 1)
            }
        }
        let title = kind == .shell ? "Session ready" : "Start a conversation"
        let detail =
            kind == .shell
            ? "Run a command in this session to get started."
            : "Ask a question or describe what you’d like to work on."
        let action = owner.map {
            UIContentState.Action<HitAction>(
                kind == .shell ? "Write a command" : "Write a message", .sessionCompose,
                value: $0.encoded)
        }
        UIContentState.draw(
            title, detail: detail, icon: kind == .shell ? .process : .conversation, in: rect,
            action: action, focused: focused, into: &list)
    }
}
