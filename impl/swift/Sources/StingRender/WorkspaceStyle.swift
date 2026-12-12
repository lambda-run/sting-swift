import OneShotUI
import Foundation
import StingProtocol

/// Shared dimensions keep rendered controls, hit areas and native editors aligned.
public enum WorkspaceStyle {
    public struct EdgeInsets: Sendable {
        public var left, top, right, bottom: Double
        public init(left: Double, top: Double, right: Double, bottom: Double) {
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
        }
    }
    public static let dividerWidth = UISpacing.xxs.points
    public static let footerHeight = UISpacing.xl.points
    public static let sidebarWidth = 192.0
    public static let rowHeight = UISpacing.xl.points
    public static let paneRadius = 12.0
    public static let glassPaneRadius = 18.0
    public static let paneHeaderHeight = UISpacing.xl.points + UISpacing.xs.points
    public static let paneTitleInset = 44.0
    static func spacingDensity(for width: Double) -> UISpacing.Density {
        if width < 420 { return .compact }
        return width < 900 ? .comfortable : .spacious
    }
    /// Shared horizontal inset for reading and editing inside a pane.
    public static func contentInset(for width: Double) -> Double {
        min(max(0, width / 4), UISpacing.md.points(in: spacingDensity(for: width)))
    }
    public static func metricCapacity(width: Double) -> Int {
        max(1, min(MetricSlots.maximumSlots, Int(max(0, width) / 96)))
    }
    public static func surface(
        _ frame: Rect, gap: Double = UISpacing.sm.points, workspace: Rect? = nil, edgeInsets: EdgeInsets? = nil
    ) -> Rect {
        let spacing = max(
            Appearance.paneGapRange.lowerBound, min(Appearance.paneGapRange.upperBound, gap))
        guard let workspace else { return frame.inset(spacing / 2) }
        // Adjacent panes each contribute half the gutter after the divider.
        // Window edges use independent margins; sidebar/footer edges retain
        // the pane gutter so all neighboring surfaces have equal spacing.
        // The split tree reserves a fixed interaction divider. Small visual
        // gaps must grow into it, otherwise a zero-gap layout still exposes it.
        let inner = (spacing - dividerWidth) / 2
        let edges =
            edgeInsets ?? EdgeInsets(left: spacing, top: spacing, right: spacing, bottom: spacing)
        let left = abs(frame.x - workspace.x) < 0.5 ? edges.left : inner
        let top = abs(frame.y - workspace.y) < 0.5 ? edges.top : inner
        let right =
            abs(frame.x + frame.width - workspace.x - workspace.width) < 0.5 ? edges.right : inner
        let bottom =
            abs(frame.y + frame.height - workspace.y - workspace.height) < 0.5
            ? edges.bottom : inner
        return Rect(
            frame.x + left, frame.y + top, max(0, frame.width - left - right),
            max(0, frame.height - top - bottom))
    }
    public static func content(
        _ frame: Rect, gap: Double = UISpacing.sm.points, workspace: Rect? = nil, edgeInsets: EdgeInsets? = nil
    ) -> Rect {
        let surface = surface(frame, gap: gap, workspace: workspace, edgeInsets: edgeInsets)
        return Rect(
            surface.x, surface.y + paneHeaderHeight, surface.width,
            max(0, surface.height - paneHeaderHeight))
    }
}
