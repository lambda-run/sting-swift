import Testing
@testable import OneShotUICatalogSupport

struct IntrinsicMeasurementsTests {
    @Test func exactWidthsReuseValuesAndEvictedWidthsAreMeasuredAgain() {
        let cache = IntrinsicMeasurements<Int>(capacity: 2)
        var measurements = 0
        func measure(_ width: Double) -> Int {
            cache.value(for: width) {
                measurements += 1
                return measurements
            }
        }
        #expect(measure(300) == 1)
        #expect(measure(300) == 1)
        #expect(measure(300.25) == 2)
        #expect(measure(301) == 3)
        #expect(measure(300.25) == 2)
        #expect(measure(300) == 4)
    }
}
