import OneShotUI
import Foundation

/// Compact continuous controls and broad stepped controls share input bounds,
/// while retaining the track density appropriate to their containing surface.
public struct SliderGeometry: Sendable {
    public enum Style: Sendable {
        case compact, stepped

        public var trackHeight: Double { self == .compact ? 6 : 20 }
        public var thumbDiameter: Double { self == .compact ? 18 : 24 }
        fileprivate var endpointInset: Double { self == .compact ? 8 : 10 }
    }

    public let style: Style
    public let track: Rect
    public let hitRect: Rect
    public var startX: Double { track.x + trackOverhang }
    public var endX: Double { track.x + track.width - trackOverhang }
    private var trackOverhang: Double { style == .stepped ? style.trackHeight / 2 : 0 }

    public init(width: Double, centerY: Double, style: Style) {
        self.style = style
        let inset = SurfaceChrome.contentInset
        let start = inset + style.endpointInset
        let end = max(start + 1, width - start)
        let overhang = style == .stepped ? style.trackHeight / 2 : 0
        track = Rect(
            start - overhang, centerY - style.trackHeight / 2,
            end - start + 2 * overhang, style.trackHeight)
        hitRect = Rect(
            inset, centerY - SurfaceChrome.controlSide / 2,
            max(1, width - 2 * inset), SurfaceChrome.controlSide)
    }

    public func fraction(at x: Double) -> Double {
        guard x.isFinite else { return 0 }
        return min(1, max(0, (x - startX) / (endX - startX)))
    }

    public func thumbX(fraction: Double) -> Double {
        startX + min(1, max(0, fraction)) * (endX - startX)
    }
}
