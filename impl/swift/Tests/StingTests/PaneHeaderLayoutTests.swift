import Testing
@testable import StingRender

@Suite struct PaneHeaderLayoutTests {
    @Test func closingCannotBeginAPaneDrag() {
        for width in [80.0, 180, 440, 1200] {
            let surface = Rect(17.5, 31.5, width, 300)
            let header = PaneHeaderLayout(surface: surface)
            let closeX = header.closeTarget.x + header.closeTarget.width / 2
            let closeY = header.closeTarget.y + header.closeTarget.height / 2
            #expect(!header.dragTarget.contains(closeX, closeY))
            #expect(header.title.x + header.title.width <= header.closeTarget.x)
            #expect(header.closeIcon.x + header.closeIcon.width / 2 == closeX)
            #expect(header.closeIcon.y + header.closeIcon.height / 2 == closeY)
            #expect(header.closeTarget.y >= surface.y)
            #expect(
                header.closeTarget.y + header.closeTarget.height <= surface.y
                    + WorkspaceStyle.paneHeaderHeight)
        }
    }
}
