import OneShotUI
import Foundation
import StingProtocol

private enum ModelControlCopy {
    static let thinking = "Thinking"
    static let speed = "Speed"
    static let automatic = "Auto"
    static let chooseModel = "Choose a model"
    static let fastUsage = "Fast processing uses a higher usage rate"
}

public struct ModelControls: Sendable {
    public var efforts: [ReasoningEffort]
    public var speeds: [InferenceSpeed]
    public var options: InferenceOptions
    public init(efforts: [ReasoningEffort], speeds: [InferenceSpeed], options: InferenceOptions) {
        self.efforts = efforts
        self.speeds = speeds
        self.options = options
    }
    public static let sliderHeight = 80.0
    public var height: Double {
        58 + (efforts.isEmpty ? 0 : Self.sliderHeight) + (speeds.isEmpty ? 0 : Self.sliderHeight)
    }
    public func index(for action: HitAction) -> Int {
        if action == .effort {
            return options.effort.flatMap { efforts.firstIndex(of: $0).map { $0 + 1 } } ?? 0
        }
        return options.speed.flatMap { speeds.firstIndex(of: $0).map { $0 + 1 } } ?? 0
    }
    public func count(for action: HitAction) -> Int {
        (action == .effort ? efforts.count : speeds.count) + 1
    }
    public var actions: [HitAction] {
        (efforts.isEmpty ? [] : [.effort]) + (speeds.isEmpty ? [] : [.speed])
    }
    public func values(for action: HitAction) -> [String] {
        [ModelControlCopy.automatic]
            + (action == .effort ? efforts.map(\.title) : speeds.map(\.title))
    }
    public func sliderLayout(width: Double, for action: HitAction) -> UISliderLayout? {
        guard width.isFinite, width > 2 * SurfaceChrome.contentInset + 18,
            let row = actions.firstIndex(of: action)
        else { return nil }
        return UISliderLayout(
            in: Rect(
                SurfaceChrome.contentInset, 62 + Double(row) * Self.sliderHeight,
                width - 2 * SurfaceChrome.contentInset, 40))
    }
    public func index(atX x: Double, width: Double, for action: HitAction) -> Int {
        let fraction = sliderLayout(width: width, for: action)?.fraction(at: x) ?? 0
        return Int((fraction * Double(count(for: action) - 1)).rounded())
    }
    /// Native accessibility sends Double strings ("2.0"); discrete settings
    /// retain the same Auto=0 mapping as pointer and keyboard input.
    public func index(from payload: String, for action: HitAction) -> Int? {
        guard actions.contains(action), let number = Double(payload), number.isFinite else {
            return nil
        }
        return Int(UISliderValue(number, range: 0...Double(count(for: action) - 1)).value)
    }
    public func draw(width: Double, celebration: Double = 1, into list: inout DisplayList) {
        ModelControlSliders(self).draw(self, width: width, celebration: celebration, into: &list)
    }
    fileprivate func drawDecoration(
        width: Double, celebration: Double, into list: inout DisplayList
    ) {
        if !speeds.isEmpty {
            if options.speed == .fast {
                let y = 42 + Double(actions.firstIndex(of: .speed) ?? 0) * Self.sliderHeight
                let t = min(1, max(0, celebration)), bounce = sin(t * .pi)
                list.commands.append(
                    .rotatedIcon(
                        Rect(width - 98, y - 2 - bounce * 4, 16 + bounce * 2, 16 + bounce * 2),
                        .rocket, .accent, -bounce * 0.12))
            }
        }
        list.text(
            options.speed == .fast ? ModelControlCopy.fastUsage : ModelControlCopy.chooseModel,
            SurfaceChrome.contentInset, height - 17, width - 2 * SurfaceChrome.contentInset,
            size: 10, ink: .muted)
        list.commands.append(
            .line(
                SurfaceChrome.selectionInset, height, width - SurfaceChrome.selectionInset, height,
                0.5, .line))
    }
}

/// The production adapter retains shared slider motion and pointer capture.
/// Geometry, stepping, keyboard behavior and AX metadata come from OneShotUI.
public struct ModelControlSliders: Sendable {
    private var sliders: [HitAction: UIMagnetSlider] = [:]
    private var labels: [HitAction: [String]] = [:]
    private var drag = UISliderDrag()
    private var capture: (action: HitAction, layout: UISliderLayout)?
    public init(_ controls: ModelControls) { synchronize(controls, at: 0, reducedMotion: true) }
    public var isAnimating: Bool { sliders.values.contains(where: { $0.isAnimating }) }
    public var draggingControl: HitAction? { capture?.action }

    private mutating func synchronize(
        _ controls: ModelControls, at time: Double, reducedMotion: Bool
    ) {
        for action in Array(sliders.keys) where !controls.actions.contains(action) {
            sliders.removeValue(forKey: action)
            labels.removeValue(forKey: action)
            if capture?.action == action {
                capture = nil
                drag.end()
            }
        }
        for action in controls.actions {
            let values = controls.values(for: action), value = Double(controls.index(for: action))
            if labels[action] != values {
                // The readout already names each stop. Unlabelled marks keep
                // the shared floating bubble from duplicating that header.
                sliders[action] = UIMagnetSlider(
                    value: value, range: 0...Double(values.count - 1),
                    marks: values.indices.map { .point(Double($0)) },
                    describe: { values[min(values.count - 1, max(0, Int($0.rounded())))] })
                labels[action] = values
                if capture?.action == action {
                    capture = nil
                    drag.end()
                }
            } else if sliders[action]?.value != value {
                sliders[action]?.setValue(
                    value, at: time, settle: true, reducedMotion: reducedMotion)
            }
        }
    }
    public mutating func advance(
        _ controls: ModelControls, at time: Double, visible: Bool = true, focused: HitAction? = nil,
        reducedMotion: Bool = false
    ) {
        guard time.isFinite else { return }
        synchronize(controls, at: time, reducedMotion: reducedMotion)
        for action in Array(sliders.keys) {
            sliders[action]?.advance(
                at: time, visible: visible, focused: focused == action, reducedMotion: reducedMotion
            )
        }
        if !visible {
            capture = nil
            drag.end()
        }
    }
    public mutating func beginDrag(
        _ action: HitAction, x: Double, width: Double, controls: ModelControls, at time: Double,
        option: Bool = false, reducedMotion: Bool = false
    ) -> Int? {
        guard x.isFinite, time.isFinite,
            let layout = controls.sliderLayout(width: width, for: action)
        else { return nil }
        synchronize(controls, at: time, reducedMotion: reducedMotion)
        endDrag(at: time, reducedMotion: reducedMotion)
        guard var slider = sliders[action] else { return nil }
        drag.begin(id: action.rawValue, layout: layout, x: x, value: slider.configuration)
        let raw = drag.value(at: x, layout: layout, configuration: slider.configuration)
        guard
            slider.beginDrag(
                rawValue: raw, pixels: layout.track.width, at: time, option: option,
                reducedMotion: reducedMotion)
        else {
            drag.end()
            return nil
        }
        capture = (action, layout)
        sliders[action] = slider
        return Int(slider.value)
    }
    public mutating func drag(
        to x: Double, at time: Double, option: Bool = false, reducedMotion: Bool = false
    ) -> Int? {
        guard x.isFinite, time.isFinite, let capture, var slider = sliders[capture.action] else {
            return nil
        }
        let raw = drag.value(at: x, layout: capture.layout, configuration: slider.configuration)
        slider.drag(
            rawValue: raw, pixels: capture.layout.track.width, at: time, option: option,
            reducedMotion: reducedMotion)
        sliders[capture.action] = slider
        return Int(slider.value)
    }
    public mutating func endDrag(at time: Double, reducedMotion: Bool = false) {
        if let capture { sliders[capture.action]?.endDrag(at: time, reducedMotion: reducedMotion) }
        capture = nil
        drag.end()
    }
    public mutating func key(
        _ key: UIMagnetSlider.Key, for action: HitAction, controls: ModelControls, at time: Double,
        reducedMotion: Bool = false
    ) -> Int? {
        guard time.isFinite else { return nil }
        synchronize(controls, at: time, reducedMotion: reducedMotion)
        guard var slider = sliders[action] else { return nil }
        slider.key(key, at: time, reducedMotion: reducedMotion)
        sliders[action] = slider
        return Int(slider.value)
    }
    public mutating func cancel(at time: Double) {
        for action in Array(sliders.keys) { sliders[action]?.cancel(at: time) }
        capture = nil
        drag.end()
    }
    public func draw(
        _ controls: ModelControls, width: Double, celebration: Double = 1,
        focused: HitAction? = nil, at time: Double = 0, reducedMotion: Bool = false,
        into list: inout DisplayList
    ) {
        guard width.isFinite, width > 2 * SurfaceChrome.contentInset + 18 else { return }
        for action in controls.actions {
            guard let layout = controls.sliderLayout(width: width, for: action),
                let slider = sliders[action]
            else { continue }
            let title = action == .effort ? ModelControlCopy.thinking : ModelControlCopy.speed,
                y = layout.hitRect.y - 20
            list.text(
                title, SurfaceChrome.contentInset, y,
                max(0, width / 2 - SurfaceChrome.contentInset), size: 11, ink: .muted)
            list.commands.append(
                .rightText(
                    Rect(width / 2, y, width / 2 - SurfaceChrome.contentInset, 20),
                    slider.formattedValue, 12, .accent, false))
            let previousHits = list.hits.count
            slider.drawTrack(
                id: "model." + action.rawValue, label: title, in: layout,
                focused: focused == action, sliderAction: action, at: time,
                reducedMotion: reducedMotion, into: &list)
            if list.hits.count > previousHits {
                list.hits[previousHits].accessibilityValueDescription = slider.formattedValue
                list.hits[previousHits].accessibilityOrientation = .horizontal
            }
        }
        controls.drawDecoration(width: width, celebration: celebration, into: &list)
    }
}
