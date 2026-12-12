import AppKit
import StingRender
import OneShotUICatalogSupport

@MainActor enum GalleryCheckSupport {
    static func frame(
        _ controller: UILibraryWindow, width: Double? = nil, height: Double? = nil
    ) -> DisplayList {
        controller.surface.draw()
        let bounds = controller.surface.bounds
        let width = width ?? bounds.width, height = height ?? bounds.height
        var list = DisplayList(width: width, height: height)
        controller.render(&list, width: width, height: height)
        return list
    }

    static func jump(
        _ controller: UILibraryWindow, card: Int, width: Double, relative: Double = 0,
        frame: () -> DisplayList
    ) {
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(card, width: width).y + relative - UILibrary.contentTop + 8)
        _ = frame()
    }
}
