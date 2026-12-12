import Foundation
import Testing
import StingRender

struct SliderComponentTests {
    @Test func valuesSnapClampAndKeepContinuousGlassValues() {
        #expect(UISliderValue(63, range: 0...100, step: 5).value == 65)
        #expect(UISliderValue(99, range: 0...97, step: 5).value == 97)
        #expect(UISliderValue(.nan).value == 0)
        #expect(UISliderValue(40).adjusting(by: Double.greatestFiniteMagnitude).value == 100)
        #expect(UISliderValue(40).adjusting(by: -Double.greatestFiniteMagnitude).value == 0)
        let glass = UISliderValue(
            0.435, range: 0.08...0.95, step: 0.01, accessibilityScale: 100, snapsToStep: false)
        #expect(glass.value == 0.435 && abs(glass.adjusting(by: 1).value - 0.445) < 0.000001)
        #expect(glass.setting(5).value == 0.95)
    }
    @Test func geometryAndCapturePreserveTheGrabOffset() {
        let layout = UISliderLayout(in: Rect(40, 50, 240, 44)), value = UISliderValue(50)
        var drag = UISliderDrag()
        drag.begin(id: "volume", layout: layout, x: layout.x(for: 0.5) + 5, value: value)
        #expect(drag.value(at: layout.x(for: 0.5) + 5, layout: layout, configuration: value) == 50)
        #expect(drag.value(at: -100, layout: layout, configuration: value) == 0)
        #expect(drag.value(at: 1000, layout: layout, configuration: value) == 100)
        drag.end()
        #expect(drag.id == nil)
    }
    @Test func rangeHandlesNeverCrossAndKeepGlobalStepAlignment() {
        var range = UIRangeSliderValue(lower: 200, upper: 750, range: 0...1000, step: 10)
        range = range.changing(lower: 990)
        #expect(range.lower == 750 && range.upper == 750)
        range = range.changing(upper: 20)
        #expect(range.lower == 750 && range.upper == 750)
        range = range.changing(lower: 325)
        #expect(range.lower == 330 && range.upperControl.minimum == 330)
        #expect(range.upperControl.adjusting(by: -100).value == 330)
        let movedTogether = range.changing(lower: 800, upper: 900)
        #expect(movedTogether.lower == 800 && movedTogether.upper == 900)
    }
    @Test func rangeExportsDistinctAccessibleHandlesEvenAtCoincidence() throws {
        var list = DisplayList(width: 400, height: 160)
        let value = UIRangeSliderValue(lower: 50, upper: 50)
        UISlider.drawRange(
            value, label: "price", id: "price", layout: UISliderLayout(in: Rect(20, 20, 360, 44)),
            action: .adjustSlider, into: &list)
        #expect(list.hits.count == 2)
        #expect(Set(list.hits.compactMap(\.keyboardID)).count == 2)
        #expect(list.hits[0].slider?.maximum == 50 && list.hits[1].slider?.minimum == 50)
        let restored = try JSONDecoder().decode(DisplayList.self, from: JSONEncoder().encode(list))
        #expect(restored.hits[0].slider == list.hits[0].slider)
        let legacy = try JSONDecoder().decode(
            HitRegion.self,
            from: Data(
                #"{"rect":{"x":0,"y":0,"width":10,"height":10},"action":"select","value":"old"}"#
                    .utf8))
        #expect(legacy.slider == nil)
    }
}
