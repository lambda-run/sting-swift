import OneShotUI
import Foundation

public enum AvatarState: String, Codable, Sendable { case normal, attention }

public enum AvatarRenderer {
    public static func draw(
        state: AvatarState, normal: String, attention: String, in rect: Rect, time: Double,
        reducedMotion: Bool, attentionInk: Ink = Ink(0.45, 0.8, 1), into list: inout DisplayList
    ) {
        if state == .attention {
            let strength = reducedMotion ? 0.55 : 0.35 + 0.30 * (sin(time * 2.6) + 1) / 2
            list.commands.append(
                .imageGlow(
                    rect, normal, 6, Ink(attentionInk.r, attentionInk.g, attentionInk.b, strength)))
        }
        list.commands.append(.tintedImage(rect, normal, .accent))
    }
}
