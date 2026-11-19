import OneShotUI
import Foundation

/// App-owned window controls and drag area share geometry with the workspace layout.
public enum WorkspaceChrome {
    public static let height = 42.0
    public static func draw(width: Double, state: CanvasState? = nil, into list: inout DisplayList)
    {
        list.fill(Rect(0, 0, width, height), .panel)
        list.hits.append(HitRegion(Rect(0, 0, width, height), .windowDrag))
        if width >= 240 {
            let logo = Rect(width - 46, 8, 30, 30)
            if let state, let normal = state.avatarNormalPath {
                AvatarRenderer.draw(
                    state: state.avatarState, normal: normal,
                    attention: state.avatarAttentionPath ?? normal,
                    in: logo, time: state.animationTime,
                    reducedMotion: state.reduceMotion || !state.attentionPulsing,
                    attentionInk: state.attentionInk, into: &list)
            } else {
                list.commands.append(.icon(logo.inset(5), .workspace, .accent))
            }
            list.commands.append(.wordmark(Rect((width - 90) / 2, 7, 90, 28), "STING", .accent))
            if let state, state.unreadCount > 0 {
                let count = state.unreadCount > 99 ? "99+" : String(state.unreadCount)
                let diameter = state.unreadCount > 99 ? 26.0 : state.unreadCount > 9 ? 22.0 : 18.0
                let badge = Rect(width - 8 - diameter, 1, diameter, diameter)
                list.commands.append(.ellipse(badge, Ink.hex(0xe53935)))
                list.commands.append(.centerText(badge, count, 10, Ink(1, 1, 1), false))
            }
            list.hits.append(
                HitRegion(
                    Rect(width - 50, 1, 48, 40), .attention,
                    accessibilityLabel:
                        "Notifications\(state.map { $0.unreadCount>0 ? ", \($0.unreadCount) unread":"" } ?? "")"
                ))
        }
        let buttons: [(HitAction, Ink)] = [
            (.windowClose, Ink.hex(0xff6058)), (.windowMinimize, Ink.hex(0xffbd2e)),
            (.windowZoom, Ink.hex(0x28c840)),
        ]
        for (index, item) in buttons.enumerated() {
            let x = 16 + Double(index) * 22, y = 15.0
            list.commands.append(.ellipse(Rect(x, y, 12, 12), item.1))
            let symbol = Ink(0.08, 0.1, 0.1, 0.7)
            if index == 0 {
                list.commands.append(.line(x + 3.5, y + 3.5, x + 8.5, y + 8.5, 1, symbol))
                list.commands.append(.line(x + 8.5, y + 3.5, x + 3.5, y + 8.5, 1, symbol))
            } else if index == 1 {
                list.commands.append(.line(x + 3, y + 6, x + 9, y + 6, 1, symbol))
            } else {
                list.commands.append(.line(x + 3, y + 8.5, x + 8.5, y + 3, 1, symbol))
                list.commands.append(.line(x + 5.5, y + 3, x + 8.5, y + 3, 1, symbol))
                list.commands.append(.line(x + 8.5, y + 3, x + 8.5, y + 6, 1, symbol))
            }
            list.hits.append(HitRegion(Rect(x - 4, y - 6, 20, 24), item.0))
        }
    }
}
