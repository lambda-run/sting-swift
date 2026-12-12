import OneShotUI
import Foundation

public enum GlassControl: CaseIterable, Sendable {
    case opacity, blur, refresh
    public var title: String {
        switch self {
        case .opacity: "Tint opacity"
        case .blur: "Blur amount"
        case .refresh: AppearanceSettings.blurRefreshRate.title
        }
    }
    public var action: HitAction {
        switch self {
        case .opacity: .opacity
        case .blur: .blur
        case .refresh: .backdropRefreshRate
        }
    }
    public var range: ClosedRange<Double> {
        switch self {
        case .opacity: GlassMaterial.opacityRange
        case .blur: GlassMaterial.blurRange
        case .refresh: 0...2
        }
    }
    public var stops: [(Double, String)] {
        switch self {
        case .opacity:
            [
                (range.lowerBound, "8%"), (Appearance.defaultGlassOpacity, "Default"),
                (range.upperBound, "95%"),
            ]
        case .blur: [(0, "0"), (0.5, "Native"), (1, "100%")]
        case .refresh: [(0, "30"), (1, "60"), (2, "120 · Adaptive")]
        }
    }
    public init?(action: HitAction) {
        switch action {
        case .opacity: self = .opacity
        case .blur: self = .blur
        case .backdropRefreshRate: self = .refresh
        default: return nil
        }
    }
    public func value(in appearance: Appearance) -> Double {
        switch self {
        case .opacity: appearance.surfaceOpacity
        case .blur: appearance.usesNativeBlur ? 0.5 : appearance.blurAmount
        case .refresh:
            Double(GlassRefreshRate.allCases.firstIndex(of: appearance.blurRefreshRate) ?? 1)
        }
    }
    public func set(_ value: Double, in appearance: inout Appearance) {
        switch self {
        case .opacity: appearance.setGlassOpacity(value)
        case .blur:
            appearance.setGlassBlurAmount(value)
            appearance.glassNativeBlur = abs(value - 0.5) < 0.000001
        case .refresh:
            guard value.isFinite else { return }
            appearance.glassRefreshRate =
                GlassRefreshRate.allCases[Int(min(2, max(0, value.rounded())))]
        }
    }
}

/// One continuous slider geometry serves both drawing and pointer input.
public struct GlassSlider: Sendable {
    public let control: GlassControl
    public let geometry: SliderGeometry
    public var track: Rect { geometry.track }
    public var hitRect: Rect { geometry.hitRect }
    public init(_ control: GlassControl, width: Double) {
        self.control = control
        geometry = SliderGeometry(
            width: width, centerY: control == .opacity ? 115 : (control == .blur ? 217 : 345),
            style: .compact)
    }
    public func value(at x: Double) -> Double {
        guard x.isFinite else { return control.range.lowerBound }
        let fraction = geometry.fraction(at: x)
        return control.range.lowerBound + fraction
            * (control.range.upperBound - control.range.lowerBound)
    }
    /// Small attraction zones leave the rest of the track continuous.
    public func snappedValue(at x: Double) -> Double {
        let value = value(at: x)
        if control == .refresh { return value.rounded() }
        if let stop = control.stops.min(by: {
            abs(thumbX(for: $0.0) - x) < abs(thumbX(for: $1.0) - x)
        }),
            abs(thumbX(for: stop.0) - x) <= 8
        {
            return stop.0
        }
        return value
    }
    public func thumbX(for value: Double) -> Double {
        let bounded = min(control.range.upperBound, max(control.range.lowerBound, value))
        return geometry.thumbX(
            fraction: (bounded - control.range.lowerBound)
                / (control.range.upperBound - control.range.lowerBound))
    }
}

/// Capture a single slider until release, preserving where the thumb was grabbed.
public struct GlassSliderDrag: Sendable {
    public private(set) var control: GlassControl?
    private var grabOffset = 0.0
    public init() {}
    public mutating func begin(_ slider: GlassSlider, x: Double, value: Double) {
        control = slider.control
        let offset = x - slider.thumbX(for: value)
        grabOffset = abs(offset) <= 12 ? offset : 0
    }
    public func value(at x: Double, width: Double) -> Double? {
        guard let control else { return nil }
        return GlassSlider(control, width: width).snappedValue(at: x - grabOffset)
    }
    public mutating func end() {
        control = nil
        grabOffset = 0
    }
}

public enum GlassControls {
    public static let windowWidth = 440.0
    public static let windowHeight = 452.0
    public static let title = "Glass"
    private static let inset = SurfaceChrome.contentInset
    public static func draw(
        _ appearance: Appearance, focused: GlassControl? = nil, adjustableBlur: Bool = true,
        into list: inout DisplayList
    ) {
        let width = list.width
        for control in GlassControl.allCases {
            let slider = GlassSlider(control, width: width), value = control.value(in: appearance)
            let y = slider.track.y - 44
            list.text(control.title, inset, y, width - 120, size: 14)
            let label: String
            switch control {
            case .opacity: label = "\(Int((value*100).rounded()))%"
            case .blur:
                label =
                    appearance.blursBackground
                    ? (appearance.usesNativeBlur || !adjustableBlur
                        ? "Native" : "\(Int((value*100).rounded()))%") : "Off"
            case .refresh:
                label =
                    appearance.blurRefreshRate == .adaptive
                    ? "≤120 FPS" : "\(appearance.blurRefreshRate.rawValue) FPS"
            }
            list.commands.append(
                .rightText(Rect(width - inset - 100, y - 2, 100, 24), label, 16, .text, true))
            UISlider.draw(
                UISliderValue(
                    value, range: control.range, step: control == .refresh ? 1 : 0.01,
                    accessibilityScale: control == .refresh ? 1 : 100,
                    snapsToStep: control == .refresh), label: control.title,
                id: "glass.\(control.action.rawValue)",
                layout: UISliderLayout(track: slider.track, hitRect: slider.hitRect),
                focused: focused == control, action: control.action, into: &list)
            if control == .blur && !adjustableBlur {
                list.hits.removeAll { $0.action == control.action }
            }
            for (index, stop) in control.stops.enumerated() {
                let x = slider.thumbX(for: stop.0)
                list.commands.append(
                    .line(x, slider.track.y + 10, x, slider.track.y + 16, 1, .muted))
                let w = 100.0,
                    left = index == 0 ? x : (index == control.stops.count - 1 ? x - w : x - w / 2)
                let rect = Rect(left, slider.track.y + 22, w, 18)
                if index == control.stops.count - 1 {
                    list.commands.append(.rightText(rect, stop.1, 10, .muted, false))
                } else if index == 0 {
                    list.text(stop.1, left, rect.y, w, size: 10, ink: .muted)
                } else {
                    list.commands.append(.centerText(rect, stop.1, 10, .muted, false))
                }
                if control == .blur && stop.0 == 0.5 {
                    list.hits.append(
                        .init(
                            Rect(x - 32, rect.y - 2, 64, 22), .blur, "0.5",
                            accessibility: .init(label: "Use native blur")))
                }
            }
        }
        if adjustableBlur {
            list.text(
                "Native uses macOS blur. Drag past it for custom blur.", inset, 270,
                width - 2 * inset, size: 11, ink: .muted)
        } else {
            list.text(
                "Fixed native blur · screen access enables the radius", inset, 263,
                width - 2 * inset, size: 10, ink: .muted)
            list.text(
                "Enable adjustable blur…", inset, 281, width - 2 * inset, size: 11, ink: .accent)
            list.hits.append(.init(Rect(inset, 273, 240, 30), .backdropAccess, ""))
        }
    }
}
