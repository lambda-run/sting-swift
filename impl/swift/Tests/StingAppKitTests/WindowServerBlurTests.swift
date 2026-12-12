import StingAppKit
import Testing

@MainActor
struct WindowServerBlurTests {
    @Test func updatesOnlyOnRadiusChangesAndClearsBeforeReparenting() {
        var calls: [[UInt32]] = []
        var blur = WindowServerBlur { window, radius in
            calls.append([window, radius])
            return true
        }
        let first = blur.update(windowNumber: 10, radius: 4.2)
        #expect(first)
        let unchanged = blur.update(windowNumber: 10, radius: 4.4)
        #expect(unchanged)
        let reparented = blur.update(windowNumber: 20, radius: 0.2)
        #expect(reparented)
        let cleared = blur.update(windowNumber: 20, radius: nil)
        #expect(!cleared)
        #expect(!blur.active)
        #expect(calls == [[10, 4], [10, 0], [20, 1], [20, 0]])
    }

    @Test func rejectedRadiusClearsPreviousEffectAndAllowsFallback() {
        var calls: [UInt32] = []
        var blur = WindowServerBlur { _, radius in
            calls.append(radius)
            return radius != 5
        }
        let invalid = blur.update(windowNumber: -1, radius: 3)
        #expect(!invalid)
        let accepted = blur.update(windowNumber: 10, radius: 3)
        #expect(accepted)
        let rejected = blur.update(windowNumber: 10, radius: 5)
        #expect(!rejected)
        #expect(!blur.active)
        #expect(calls == [3, 5, 0])
    }
}
