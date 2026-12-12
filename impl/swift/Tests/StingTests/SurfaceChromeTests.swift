import Testing
@testable import StingRender

@Suite struct SurfaceChromeTests {
    @Test func closeControlFitsHeaderAndSharesTrailingContentGuide() {
        for width in [280.0, 440, 570, 1_000] {
            let hit = SurfaceChrome.closeTarget(width: width)
            let icon = SurfaceChrome.closeIcon(width: width)
            #expect(hit.x >= SurfaceChrome.contentInset)
            #expect(hit.y >= 0)
            #expect(hit.y + hit.height <= SurfaceChrome.headerHeight)
            #expect(hit.x + hit.width <= width)
            #expect(icon.x >= hit.x && icon.y >= hit.y)
            #expect(icon.x + icon.width <= hit.x + hit.width)
            #expect(icon.y + icon.height <= hit.y + hit.height)
            #expect(icon.x + icon.width == width - SurfaceChrome.contentInset)
            #expect(icon.x + icon.width / 2 == hit.x + hit.width / 2)
            #expect(icon.y + icon.height / 2 == hit.y + hit.height / 2)
        }
    }
}
