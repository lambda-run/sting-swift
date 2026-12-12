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
            let logo = Rect(width - 64, 6, 30, 30)
            if let state, let normal = state.avatarNormalPath {
                AvatarRenderer.draw(
                    state: state.notificationBadge.needsDecision ? .attention : .normal,
                    normal: normal,
                    in: logo, time: state.animationTime,
                    reducedMotion: state.reduceMotion || !state.attentionPulsing,
                    attentionInk: state.attentionInk, into: &list)
            } else {
                list.commands.append(.icon(logo.inset(5), .workspace, .accent))
            }
            list.commands.append(.wordmark(Rect((width - 74) / 2, 5, 74, 28), "STING", .accent))
            let status = state?.notificationBadge ?? .unread(0)
            if status.count > 0 {
                let badgeWidth = 18 + Double(status.text.count - 1) * 4
                let badge = Rect(width - 34, 12, badgeWidth, 18)
                list.commands.append(.rounded(badge, 9, Ink.hex(0xe53935)))
                list.commands.append(.centerText(badge, status.text, 10, Ink(1, 1, 1), false))
            }
            list.hits.append(
                HitRegion(
                    Rect(width - 66, 1, 64, 40), .attention,
                    accessibility: .init(label: "Notifications, " + status.label)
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
