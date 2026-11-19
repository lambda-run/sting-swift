import Testing
import StingRender

struct ChoiceListLayoutTests {
    @Test func compactAndDetailedMenusKeepTheirFinalRowInsideTheViewport() {
        for hasDetails in [false, true] {
            for count in [0, 1, 6, 17] {
                let layout = ChoiceListLayout(
                    count: count, hasDetails: hasDetails, headerHeight: 38)
                let first = layout.firstRow(revealing: count - 1, current: 0)
                let range = layout.visibleRange(firstRow: first)
                #expect(range.count == min(count, 6))
                if count > 0 {
                    #expect(range.contains(count - 1))
                    let last = layout.row(index: count - 1, firstRow: first, width: 280)
                    #expect(
                        last.y + last.height <= layout.height - ChoiceListLayout.Metrics.bottomInset
                    )
                    #expect(last.x >= 0 && last.x + last.width <= 280)
                }
            }
        }
        let compact = ChoiceListLayout(count: 6, hasDetails: false, headerHeight: 8)
        let detailed = ChoiceListLayout(count: 6, hasDetails: true, headerHeight: 8)
        #expect(compact.height < detailed.height)
    }

    @Test func scrollingAndKeyboardRevealUseTheSameRowGeometry() {
        for hasDetails in [false, true] {
            let layout = ChoiceListLayout(count: 17, hasDetails: hasDetails, headerHeight: 220)
            var scroll = ListScrollState()
            scroll.scroll(
                pixels: layout.rowStride * 2, rowHeight: layout.rowStride,
                maximum: layout.maximumFirstRow)
            #expect(scroll.firstRow == 2)
            #expect(layout.firstRow(revealing: 7, current: scroll.firstRow) == 2)
            #expect(layout.firstRow(revealing: 8, current: scroll.firstRow) == 3)
            #expect(layout.firstRow(revealing: 1, current: scroll.firstRow) == 1)
            #expect(layout.visibleRange(firstRow: 100) == 11..<17)
        }
    }
}
