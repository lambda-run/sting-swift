import OneShotUI
import Foundation

/// A byte address belongs to a particular resource pane, including when several
/// panes show the same file. Neither a raw offset nor a resource ID is enough.
public struct HexByteTarget: ControlTargetValue, Equatable, Sendable {
    public let owner: PaneControlTarget
    public let offset: Int
    public init(owner: PaneControlTarget, offset: Int) {
        self.owner = owner
        self.offset = offset
    }

}

public struct UIHexEditorState: Sendable {
    public var status: UIEditorStatus
    public var dirty: Bool
    public var closing = false
    public var focused: HitAction?
    public var success = 1.0
    public var presses: [HitAction: Double] = [:]
    public var hovers: [HitAction: Double] = [:]
    public init(
        status: UIEditorStatus, dirty: Bool, closing: Bool = false, focused: HitAction? = nil
    ) {
        self.status = status
        self.dirty = dirty
        self.closing = closing
        self.focused = focused
    }
}

public enum UIHexEditor {
    public static func content(in rect: Rect, status: UIEditorStatus) -> Rect {
        let height = min(max(0, rect.height), UIEditorLayout.height(for: status))
        return Rect(rect.x, rect.y + height, max(0, rect.width), max(0, rect.height - height))
    }
    public static func controlValue(_ action: HitAction, owner: PaneControlTarget) -> String {
        owner.encoded + (action == .editorSave ? ".save" : ".done")
    }
    public static func owner(of hit: HitRegion) -> PaneControlTarget? {
        let suffix: String
        switch hit.action {
        case .editorSave: suffix = ".save"
        case .editorDone: suffix = ".done"
        default: return nil
        }
        guard hit.value.hasSuffix(suffix) else { return nil }
        return PaneControlTarget.decode(String(hit.value.dropLast(suffix.count)))
    }
    public static func draw(
        _ bytes: Data, totalBytes: Int, selection: Int, state: UIHexEditorState,
        owner: PaneControlTarget,
        in rect: Rect, scroll: Double = 0, at time: Double = 0, reduceMotion: Bool = false,
        into list: inout DisplayList
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let firstHit = list.hits.count
        defer {
            list.clipHits(from: firstHit, to: rect) { hit in
                switch hit.action {
                case .hexSelect: return (18, 16)
                case .editorSave, .editorDone: return (24, 24)
                default: return (1, 1)
                }
            }
        }
        let body = content(in: rect, status: state.status)
        UIEditorChrome.draw(
            status: state.status, dirty: state.dirty, closing: state.closing,
            in: Rect(rect.x, rect.y, rect.width, body.y - rect.y), value: owner.encoded, at: time,
            reduceMotion: reduceMotion,
            success: state.success, focused: state.focused, presses: state.presses,
            hovers: state.hovers,
            saveAction: .editorSave, doneAction: .editorDone, into: &list)
        for index in firstHit..<list.hits.count {
            if list.hits[index].action == .editorSave {
                list.hits[index].accessibility.label =
                    state.status.error == nil ? "Save byte edits" : "Retry saving byte edits"
            }
            if list.hits[index].action == .editorDone {
                list.hits[index].accessibility.label =
                    state.closing ? "Keep editing bytes without closing" : "Finish byte editing"
            }
        }
        guard body.height > 0 else { return }
        guard body.width >= 82, body.height >= 34 else {
            UIContentState.draw(
                "Enlarge this pane", detail: "Make room to edit bytes.", icon: .artifact, in: body,
                into: &list)
            return
        }
        HexRenderer().draw(
            bytes, totalBytes: totalBytes, selection: selection, in: body, scroll: scroll,
            owner: owner, into: &list)
    }
}
