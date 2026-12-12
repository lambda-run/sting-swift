import Foundation
import OneShotUI

public enum UIImagePreview {
    public enum State: Sendable {
        case loading
        case failure(String)
        case ready(key: String, width: Int, height: Int)
    }
    public static func draw(
        _ state: State, source: String, in bounds: Rect, controls: Bool = true,
        navigationID: String? = nil, opacity: Double = 1, at time: Double = 0,
        reduceMotion: Bool = false, focused: Bool = false,
        into list: inout DisplayList
    ) {
        let id = navigationID ?? "image:" + source
        let width = controls ? PreviewNavigation.shared.width(for: id).resolve(bounds.width) : bounds.width
        let rect = Rect(bounds.x + (bounds.width - width) / 2, bounds.y, width, bounds.height)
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
            let showsControls = controls && rect.width >= 180 && rect.height >= 112
            let header = showsControls ? 40.0 : 0, footer = showsControls ? 20.0 : 0
            let body = Rect(
                rect.x, rect.y + header, rect.width, max(0, rect.height - header - footer))
            let fitted = body.fitting(aspectRatio: Double(width) / Double(height))
            let navigable = controls || navigationID != nil
            let region = PreviewViewport(id: id, bounds: body, visible: body, content: fitted)
            let image = navigable ? PreviewNavigation.shared.frame(in: region) : fitted
            if navigable {
                list.addPreviewViewport(region)
                list.commands.append(.clip(body))
            }
            list.commands.append(
                .preparedImage(image, key, opacity.isFinite ? min(1, max(0, opacity)) : 1))
            if navigable { list.commands.append(.unclip) }
            let title =
                source.hasPrefix(SVGPreviewSource.prefix)
                ? "SVG preview" : URL(fileURLWithPath: source).lastPathComponent
            if !source.hasPrefix(SVGPreviewSource.prefix) {
                list.hits.append(
                    HitRegion(
                        image.clipped(to: body), .openMedia, source,
                        accessibility: .init(label: "Open image, \(title), \(width) by \(height) pixels")))
            }
            if showsControls {
                let reloadWidth = rect.width >= 220 ? 110.0 : 84.0
                PreviewNavigation.drawControls(
                    id: id, in: rect, viewport: rect, trailing: reloadWidth + 8, into: &list)
                list.text(
                    "\(width) × \(height)", rect.x + 4, body.y + body.height + 2,
                    rect.width - 8, size: 10, ink: .muted, mono: true)
                UIControls.button(
                    "Reload",
                    in: Rect(rect.x + rect.width - reloadWidth - 4, rect.y + 4, reloadWidth, 32),
                    variant: .ghost, state: focused ? .focused : .normal,
                    icon: reloadWidth == 110 ? .refresh : nil, action: .imageRetry,
                    value: source,
                    accessibilityLabel: "Reload image, " + title, into: &list)
            }
        }
    }
}
