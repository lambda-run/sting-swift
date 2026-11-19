import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static func carouselFixture() -> UICarousel {
        UICarousel(
            slides: UILibraryCarouselFixture.specimens.map { specimen in
                let file = URL(fileURLWithPath: specimen.filename)
                let path =
                    Bundle.main.url(
                        forResource: file.deletingPathExtension().lastPathComponent,
                        withExtension: "png")?.path
                    ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent("assets/qa/" + specimen.filename).path
                return .init(
                    imagePath: path, imageDescription: specimen.title, title: specimen.title,
                    caption: specimen.caption)
            })
    }
    /// Card105 should span the document width. The parent gallery must include
    /// this width-dependent extent in its page plan, as for the transit map.
    static func carouselCardHeight(width: Double) -> Double {
        let bodyWidth = max(0, contentWidth(width) - inset * 2 - 40)
        return bodyWidth / 2 + 28 + 112
    }
    static func carouselBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(105, width: width, scroll: scroll), bodyWidth = max(0, frame.width - 40)
        return Rect(frame.x + 20, frame.y + 76, bodyWidth, bodyWidth / 2 + 28)
    }
    static func carouselExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Carousel", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Scroll, choose a dot, or use the arrows.", x, card.y + 44, width, size: 11, ink: .muted
        )
        state.carousel.draw(
            id: "media.carousel",
            in: Rect(x, card.y + 76, width, state.carousel.height(width: width)),
            at: p.hintTime, focused: state.focusedValue, hovered: state.hoveredValue,
            compact: list.width < 640,
            reducedMotion: p.reduceMotion, into: &list)
        list.text(
            "← / → slides · Vertical scrolling moves the page", x, card.y + card.height - 26, width,
            size: 10, ink: .muted)
    }
}
