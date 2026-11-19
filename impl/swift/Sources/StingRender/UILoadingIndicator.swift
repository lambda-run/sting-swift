import Foundation
import OneShotUI

/// Loading has its own symbol. Refresh arrows remain actions, never spinners.
public enum UILoadingIndicator {
    public static func angle(at time: Double, reduceMotion: Bool = false) -> Double {
        guard !reduceMotion, time.isFinite else { return 0 }
        return time.truncatingRemainder(dividingBy: 0.9) / 0.9 * 2 * Double.pi
    }
    public static func draw(
        in rect: Rect, ink: Ink = .muted, at time: Double = 0, reduceMotion: Bool = false,
        into list: inout DisplayList
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        list.commands.append(
            .rotatedIcon(rect, .spinner, ink, angle(at: time, reduceMotion: reduceMotion)))
    }
}

/// A shared clock also covers loading buttons and activity rows. Only visible
/// indicators request another frame; completed states contain no spinner.
public enum LoadingIndicatorPainter {
    @discardableResult public static func apply(
        to list: inout DisplayList, at time: Double, reduceMotion: Bool = false
    ) -> Bool {
        var clips = [Rect(0, 0, list.width, list.height)], animating = false
        let angle = UILoadingIndicator.angle(at: time, reduceMotion: reduceMotion)
        for index in list.commands.indices {
            switch list.commands[index] {
            case .clip(let rect), .clipRounded(let rect, _):
                clips.append(rect.clipped(to: clips.last!))
            case .unclip: if clips.count > 1 { clips.removeLast() }
            case .rotatedIcon(let rect, .spinner, let ink, _):
                let visible = rect.clipped(to: clips.last!)
                let shown = visible.width > 0 && visible.height > 0 && ink.a > 0
                list.commands[index] = .rotatedIcon(rect, .spinner, ink, shown ? angle : 0)
                if shown, !reduceMotion, time.isFinite { animating = true }
            default: break
            }
        }
        return animating
    }
}
