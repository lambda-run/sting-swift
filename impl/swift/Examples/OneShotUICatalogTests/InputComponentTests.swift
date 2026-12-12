import Testing
import StingRender
import OneShotUICatalogSupport

struct InputComponentTests {
    @Test func stepperBoundsAreSafeAtIntegerLimits() {
        #expect(UIStepper.adjusted(Int.max, by: 1, in: Int.min...Int.max) == Int.max)
        #expect(UIStepper.adjusted(Int.min, by: -1, in: Int.min...Int.max) == Int.min)
        #expect(UIStepper.adjusted(99, by: -1, in: 0...10) == 9)
        #expect(UIStepper.adjusted(-99, by: 1, in: 0...10) == 1)
    }
    @Test func controlsKeepDistinctFocusAndAuthoritativeAccessibilityValues() {
        var list = DisplayList(width: 360, height: 200)
        UIStepper.draw(
            "Quantity", value: "10", id: "quantity", in: Rect(20, 20, 240, 40), canIncrease: false,
            rollingValue: 9.4,
            decreaseAction: .down, selectAction: .select, increaseAction: .up, into: &list)
        #expect(list.hits.count == 2)
        #expect(Set(list.hits.compactMap(\.keyboardID)).count == 2)
        #expect(list.hits.contains { $0.accessibility.label == "Quantity, 10" })
        UIRating.draw(
            4, id: "rating", in: Rect(20, 90, 260, 44), fill: [1: 0.2, 4: 0], into: &list)
        let stars = list.hits.filter { $0.accessibility.role == .radio }
        #expect(
            stars.count == 5
                && stars.filter { $0.accessibility.checked == true }.map(\.value) == ["rating.4"])
        #expect(stars.allSatisfy { Rect(20, 90, 260, 44).contains($0.rect) })
    }
    @Test func galleryInputsCanAdjustResetRateAndClear() {
        var state = UILibraryState()
        for _ in 0..<20 { state.activate(HitRegion(Rect(0, 0, 1, 1), .up, "input.quantity")) }
        #expect(state.quantity == 10)
        state.activate(HitRegion(Rect(0, 0, 1, 1), .select, "input.quantity"))
        #expect(state.quantity == 3)
        let invalidAccepted = state.activate(HitRegion(Rect(0, 0, 1, 1), .choose, "input.rating.6"))
        #expect(!invalidAccepted)
        state.activate(HitRegion(Rect(0, 0, 1, 1), .choose, "input.rating.4"))
        #expect(state.rating == 4)
        state.activate(HitRegion(Rect(0, 0, 1, 1), .apply, "rating.clear"))
        #expect(state.rating == 0 && state.focusedValue == "input.rating.1")
        for width in [390.0, 760, 1120] {
            let list = UILibrary.draw(
                state: state, width: width, height: UILibrary.contentHeight(width: width))
            #expect(
                list.hits.filter {
                    $0.accessibility.role == .radio && $0.value.hasPrefix("input.rating.")
                }.count == 5)
        }
        var motion = ControlMotion()
        for index in 0..<120 {
            state.quantity = index < 5 ? 0 : (index < 22 ? 10 : 0)
            motion.beginFrame(at: Double(index) / 60)
            let presentation = UILibraryPresentation(
                state: state, at: Double(index) / 60, motion: &motion)
            #expect((0...10).contains(presentation.quantity!))
            motion.endFrame()
        }
    }
}
