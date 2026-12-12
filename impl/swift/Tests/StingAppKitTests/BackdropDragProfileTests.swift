import CoreGraphics
@testable import StingAppKit
import Testing

struct BackdropDragProfileTests {
    @Test func reportsIndependentCadencesAndCropError() {
        var samples = BackdropDragSamples()
        for frame in 0...100 {
            let server = CGPoint(x: frame, y: 0)
            let app = CGPoint(x: frame / 10 * 10, y: 0)
            let expected = CGPoint(x: -frame, y: 0)
            let stale = CGPoint(x: -app.x, y: 0)
            samples.record(at: Double(frame) / 100, server: server, app: app, crop: stale, expected: expected)
        }
        #expect(samples.summary.contains("WindowServer 100.0/s · AppKit 10.0/s"))
        #expect(samples.summary.contains("crop 10.0/s (p95 origin error 9.0 pt)"))
    }

    @Test func compositorPathOnlyReportsObservableGeometry() {
        var samples = BackdropDragSamples()
        samples.record(at: 1, server: .zero, app: .zero, crop: nil, expected: nil)
        #expect(samples.summary == "insufficient samples")
        samples.record(at: 2, server: .zero, app: .zero, crop: nil, expected: nil)
        #expect(!samples.summary.contains("crop"))
    }
}
