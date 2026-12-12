import Foundation
import Testing
import StingRender
import StingProviders

struct ModelMenuTests {
    @Test func zeroAndTinyEndEventsDoNotJumpBackARow() {
        var scroll = ListScrollState()
        scroll.scroll(pixels: 30, rowHeight: 51, maximum: 12)
        scroll.scroll(pixels: 30, rowHeight: 51, maximum: 12)
        #expect(scroll.firstRow == 1)
        for value in [0, 0.0, -0.0, 0.1, 0, -0.1, Double.nan] {
            scroll.scroll(pixels: value, rowHeight: 51, maximum: 12)
            #expect(scroll.firstRow == 1)
        }
        scroll.scroll(pixels: 102, rowHeight: 51, maximum: 12)
        #expect(scroll.firstRow == 3)
        scroll.scroll(pixels: -51, rowHeight: 51, maximum: 12)
        #expect(scroll.firstRow == 3)  // Nine pixels of preceding momentum are still accumulated.
        scroll.scroll(pixels: -10, rowHeight: 51, maximum: 12)
        #expect(scroll.firstRow == 2)
    }
    @Test func edgesDiscardOverscrollAndKeyboardSeekResetsMomentum() {
        var scroll = ListScrollState()
        scroll.scroll(pixels: -1000, rowHeight: 51, maximum: 3)
        scroll.scroll(pixels: 51, rowHeight: 51, maximum: 3)
        #expect(scroll.firstRow == 1)
        scroll.scroll(pixels: 1000, rowHeight: 51, maximum: 3)
        #expect(scroll.firstRow == 3)
        scroll.scroll(pixels: -51, rowHeight: 51, maximum: 3)
        #expect(scroll.firstRow == 2)
        scroll.seek(0)
        scroll.scroll(pixels: 50, rowHeight: 51, maximum: 3)
        #expect(scroll.firstRow == 0)
    }
    @Test func modelDatesTakePriorityAndUndatedModelsUseVersionOrder() throws {
        let endpoint = ProxyEndpoint(
            baseURL: "https://api.openai.com/v1", model: "", style: .responses)
        let payload = Data(
            #"{"data":[{"id":"gpt-6-sol"},{"id":"dated-old","created":1700000000},{"id":"gpt-6.1-sol"},{"id":"dated-new","release_date":"2026-11-01"},{"id":"gpt-6.1-terra"},{"id":"custom"}]}"#
                .utf8)
        let models = try ModelDescriptor.decodeCatalog(payload, endpoint: endpoint)
        #expect(
            models.map(\.id) == [
                "dated-new", "dated-old", "gpt-6.1-sol", "gpt-6.1-terra", "gpt-6-sol", "custom",
            ])
        #expect(models[0].releasedAt != nil)
        #expect(models[2].releasedAt == nil)
    }
}
