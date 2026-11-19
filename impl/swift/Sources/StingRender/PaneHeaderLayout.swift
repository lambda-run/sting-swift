import OneShotUI
/// Compact workspace chrome. Close and drag targets share one geometry so
/// a long title can never turn the close button into a drag handle.
public struct PaneHeaderLayout: Sendable {
    private static let edgeInset = 8.0
    private static let controlSide = 32.0
    private static let iconSide = 16.0
    private static let controlGap = 8.0
    private static let titleTop = 10.0

    public static func accessoryWidth(for pane: Pane, surfaceWidth: Double) -> Double {
        let desired = surfaceWidth >= 260 ? 32.0 : 0
        return min(desired, max(0, surfaceWidth - 100))
    }
    public let dragTarget: Rect
    public let closeTarget: Rect
    public let closeIcon: Rect
    public let accessoryTarget: Rect
    public let title: Rect
    /// The same inline row is used by resource tabs and navigator view choices.
    public var tabs: Rect {
        Rect(
            dragTarget.x + min(28, dragTarget.width), dragTarget.y + 1,
            max(0, dragTarget.width - 28), min(30, dragTarget.height - 2))
    }
    public var grip: Rect {
        Rect(dragTarget.x, dragTarget.y, min(28, dragTarget.width), dragTarget.height)
    }

    public init(surface: Rect, accessoryWidth: Double = 0) {
        let side = min(Self.controlSide, max(0, surface.width - 2 * Self.edgeInset))
        let controlY = surface.y + (WorkspaceStyle.paneHeaderHeight - side) / 2
        closeTarget = Rect(surface.x + surface.width - Self.edgeInset - side, controlY, side, side)
        closeIcon = closeTarget.inset(max(0, (side - Self.iconSide) / 2))
        accessoryTarget = Rect(
            max(surface.x, closeTarget.x - Self.controlGap - accessoryWidth), controlY,
            accessoryWidth, side)
        let trailing = closeTarget.x - Self.controlGap - accessoryWidth
        let leading = surface.x + Self.edgeInset
        dragTarget = Rect(
            leading, surface.y + 2,
            max(0, trailing - leading),
            WorkspaceStyle.paneHeaderHeight - 4)
        let titleX = min(surface.x + WorkspaceStyle.paneTitleInset, trailing)
        title = Rect(
            titleX, surface.y + Self.titleTop,
            max(0, trailing - titleX),
            WorkspaceStyle.paneHeaderHeight - Self.titleTop)
    }
}
