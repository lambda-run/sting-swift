import Foundation
import OneShotUI

public typealias ImagePreviewPixels = OneShotUI.ImagePreviewPixels

public enum UIImagePreview {
    public enum State: Sendable {
        case loading
        case failure(String)
        case ready(key: String, width: Int, height: Int)
    }
    public static func draw(
        _ state: State, source: String, in rect: Rect, controls: Bool = true, opacity: Double = 1,
        at time: Double = 0, reduceMotion: Bool = false, focused: Bool = false,
        into list: inout DisplayList
    ) {
        switch state {
        case .loading:
            UIContentState.draw(
                "Loading image…", detail: "Preparing the image preview.", kind: .loading, in: rect,
                at: time, reduceMotion: reduceMotion, into: &list)
        case .failure(let message):
            UIContentState.draw(
                "Couldn’t display image", detail: message, kind: .failure, in: rect,
                action: .init("Try again", .imageRetry, value: source), focused: focused,
                into: &list)
        case .ready(let key, let width, let height):
            guard width > 0, height > 0, rect.width > 0, rect.height > 0 else { return }
            let footer = controls && rect.width >= 180 && rect.height >= 112 ? 40.0 : 0
            let body = Rect(rect.x, rect.y, rect.width, max(0, rect.height - footer))
            let image = body.fitting(aspectRatio: Double(width) / Double(height))
            list.commands.append(
                .preparedImage(image, key, opacity.isFinite ? min(1, max(0, opacity)) : 1))
            let title =
                source.hasPrefix(SVGPreviewSource.prefix)
                ? "SVG preview" : URL(fileURLWithPath: source).lastPathComponent
            if !source.hasPrefix(SVGPreviewSource.prefix) {
                list.hits.append(
                    HitRegion(
                        image, .openMedia, source,
                        accessibilityLabel: "Open image, \(title), \(width) by \(height) pixels"))
            }
            if footer > 0 {
                list.text(
                    "\(width) × \(height)", rect.x + 4, body.y + body.height + 10,
                    max(0, rect.width - 96), size: 10, ink: .muted, mono: true)
                UIControls.button(
                    "Reload", in: Rect(rect.x + rect.width - 86, body.y + body.height + 4, 82, 32),
                    variant: .ghost,
                    state: focused ? .focused : .normal, icon: .refresh, action: .imageRetry,
                    value: source,
                    accessibilityLabel: "Reload image, " + title, into: &list)
            }
        }
    }
}
