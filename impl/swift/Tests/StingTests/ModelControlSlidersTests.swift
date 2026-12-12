import Foundation
import Testing
import OneShotUI
import StingProtocol
import StingRender

struct ModelControlSlidersTests {
    private var controls: ModelControls {
        .init(efforts: [.low, .medium, .high], speeds: [.standard, .fast], options: .init())
    }
    @Test func eachSettingIsOneNamedAdjustableSliderAtNarrowAndRegularWidths() throws {
        for width in [160.0, 390] {
            var controls = controls
            controls.options = .init(effort: .high, speed: .fast)
            var frame = DisplayList(width: width, height: controls.height)
            controls.draw(width: width, into: &frame)
            #expect(frame.hits.count == 2)
            for action in controls.actions {
                let hit = try #require(frame.hits.first { $0.action == action }),
                    value = try #require(hit.slider)
                let layout = try #require(controls.sliderLayout(width: width, for: action))
                #expect(
                    value.minimum == 0 && value.maximum == Double(controls.count(for: action) - 1)
                        && value.step == 1)
                #expect(hit.keyboardID == "slider:model." + action.rawValue)
                #expect(hit.accessibility.valueDescription == (action == .effort ? "High" : "Fast"))
                #expect(hit.accessibility.orientation == .horizontal)
                #expect(hit.rect.x >= 0 && hit.rect.x + hit.rect.width <= width)
                #expect(controls.index(atX: layout.track.x, width: width, for: action) == 0)
                #expect(
                    controls.index(
                        atX: layout.track.x + layout.track.width, width: width, for: action)
                        == controls.count(for: action) - 1)
                #expect(
                    controls.index(
                        atX: layout.track.x + layout.track.width / 2, width: width, for: action)
                        == (action == .effort ? 2 : 1))
            }
        }
    }
    @Test func accessibilityDoublePayloadsUseAutoAndFiniteClamping() {
        let controls = controls
        #expect(controls.index(from: "2.0", for: .effort) == 2)
        #expect(controls.index(from: "0", for: .speed) == 0)
        #expect(controls.index(from: "1000000000000000000000", for: .effort) == 3)
        #expect(controls.index(from: "-500", for: .speed) == 0)
        for payload in ["NaN", "inf", "-inf", "bad", ""] {
            #expect(controls.index(from: payload, for: .effort) == nil)
        }
        #expect(controls.index(from: "1", for: .choose) == nil)
        #expect(
            ModelControls(efforts: [], speeds: [], options: .init()).index(from: "1", for: .speed)
                == nil)
    }
    @Test func capturedDragRetainsItsTrackAndThumbGrabOffset() throws {
        var controls = controls
        controls.options.effort = .medium
        var state = ModelControlSliders(controls)
        let layout = try #require(controls.sliderLayout(width: 390, for: .effort)),
            thumbX = layout.x(for: 2.0 / 3)
        #expect(state.beginDrag(.effort, x: thumbX + 6, width: 390, controls: controls, at: 0) == 2)
        #expect(state.draggingControl == .effort)
        #expect(state.drag(to: thumbX + 6, at: 0.1) == 2)
        // A drag outside the popover uses its original capture even when the
        // host has resized or the pointer crosses into the other setting row.
        #expect(state.drag(to: -100, at: 0.2) == 0)
        #expect(state.drag(to: 1000, at: 0.3) == 3)
        state.endDrag(at: 0.4)
        #expect(state.draggingControl == nil && state.drag(to: 100, at: 0.5) == nil)
    }
    @Test func arrowsAndEndpointKeysUseTheSameSharedDiscreteValues() {
        var controls = controls, state = ModelControlSliders(controls)
        #expect(state.key(.right, for: .effort, controls: controls, at: 0) == 1)
        controls.options.effort = .low
        #expect(state.key(.up, for: .effort, controls: controls, at: 0.1) == 2)
        controls.options.effort = .medium
        #expect(state.key(.end, for: .effort, controls: controls, at: 0.2) == 3)
        controls.options.effort = .high
        #expect(state.key(.pageDown, for: .effort, controls: controls, at: 0.3) == 2)
        controls.options.effort = .medium
        #expect(state.key(.home, for: .effort, controls: controls, at: 0.4) == 0)
        #expect(state.key(.right, for: .choose, controls: controls, at: 0.5) == nil)
    }
    @Test func resetAndCapabilityChangesReconcileWithoutStaleHitsOrCapture() throws {
        var controls = controls, state = ModelControlSliders(controls)
        _ = state.beginDrag(.speed, x: 300, width: 390, controls: controls, at: 0)
        controls.options.speed = .fast
        state.advance(controls, at: 0.1)
        controls.speeds = []
        state.advance(controls, at: 0.2)
        #expect(state.draggingControl == nil)
        var frame = DisplayList(width: 390, height: controls.height)
        state.draw(controls, width: 390, into: &frame)
        #expect(!frame.hits.contains { $0.action == .speed })
        controls.options = InferenceOptions()
        state.advance(controls, at: 0.3, reducedMotion: true)
        frame = DisplayList(width: 390, height: controls.height)
        state.draw(controls, width: 390, into: &frame)
        #expect(
            frame.hits.first?.slider?.value == 0
                && frame.hits.first?.accessibility.valueDescription == "Auto")
        #expect(!state.isAnimating)
    }
    @Test func motionSettlesAndHiddenOrReducedMotionStopsImmediately() {
        var controls = controls, state = ModelControlSliders(controls)
        state.advance(controls, at: 0)
        controls.options.effort = .high
        state.advance(controls, at: 0.1)
        #expect(state.isAnimating)
        state.advance(controls, at: 1)
        #expect(!state.isAnimating)
        controls.options.effort = .low
        state.advance(controls, at: 1.1, reducedMotion: true)
        #expect(!state.isAnimating)
        _ = state.beginDrag(.effort, x: 200, width: 390, controls: controls, at: 1.2)
        state.advance(controls, at: 1.3, visible: false)
        #expect(!state.isAnimating && state.draggingControl == nil)
    }
    @Test func narrowSpeedOnlyAndInvalidGeometryStayFinite() {
        let controls = ModelControls(efforts: [], speeds: [.fast], options: .init())
        #expect(controls.sliderLayout(width: 160, for: .speed)?.hitRect.y == 62)
        #expect(controls.sliderLayout(width: 160, for: .effort) == nil)
        for width in [0.0, 40, 49, 60, 66, .nan, .infinity] {
            var state = ModelControlSliders(controls),
                frame = DisplayList(width: 160, height: controls.height)
            #expect(state.beginDrag(.speed, x: 30, width: width, controls: controls, at: 0) == nil)
            #expect(controls.sliderLayout(width: width, for: .speed) == nil)
            state.draw(controls, width: width, into: &frame)
            #expect(frame.commands.isEmpty && frame.hits.isEmpty)
            frame.hits.append(.init(Rect(0, 0, 10, 10), .choose, "unrelated"))
            state.draw(controls, width: width, into: &frame)
            #expect(
                frame.hits.count == 1 && frame.hits[0].value == "unrelated"
                    && frame.hits[0].accessibility.valueDescription == nil)
        }
    }
}
