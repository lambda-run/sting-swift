import OneShotUI
import Foundation
import CoreText

/// A transient acknowledgement uses the same material as the surrounding UI.
/// Status remains an icon, so it cannot change text alignment with a font glyph.
public enum ToastPresentation {
    private enum Metrics {
        static let height = 44.0
        static let inset = 16.0
        static let footerGap = 8.0
        static let textX = 44.0
        static let textSize = 12.0
        static let minimumWidth = 180.0
        static let maximumWidth = 520.0
    }

    public static func draw(
        _ message: String, outerPadding: Double, rounded: Bool, glass: Bool,
        into list: inout DisplayList
    ) {
        let edgeInset = max(Metrics.inset, outerPadding)
        let availableWidth = list.width - edgeInset * 2
        let footerTop = list.height - WorkspaceStyle.footerHeight - outerPadding
        let top = footerTop - Metrics.footerGap - Metrics.height
        guard availableWidth.isFinite, availableWidth > Metrics.textX + Metrics.inset,
            top.isFinite, top >= WorkspaceChrome.height
        else { return }
        let font = CTFontCreateUIFontForLanguage(.system, Metrics.textSize, nil)!
        let attributed = NSAttributedString(
            string: message,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let textWidth = ceil(
            CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed), nil, nil, nil))
        let width = min(
            availableWidth,
            min(
                Metrics.maximumWidth,
                max(Metrics.minimumWidth, textWidth + Metrics.textX + Metrics.inset)))
        let rect = Rect(list.width - edgeInset - width, top, width, Metrics.height)
        WorkspaceSurface.panel(rect, rounded: rounded, glass: glass, into: &list)
        let iconSide = SurfaceChrome.iconSide
        list.commands.append(
            .icon(
                Rect(
                    rect.x + Metrics.inset, rect.y + (rect.height - iconSide) / 2, iconSide,
                    iconSide), .check, .accent))
        let textHeight = ceil(CTFontGetAscent(font) + CTFontGetDescent(font)) + 2
        list.text(
            message, rect.x + Metrics.textX, rect.y + (rect.height - textHeight) / 2,
            width - Metrics.textX - Metrics.inset, size: Metrics.textSize, ink: .text)
    }
}
