import OneShotUI
/// Compact workspace chrome. Close and drag targets share one geometry so
/// a long title can never turn the close button into a drag handle.
public struct PaneHeaderLayout: Sendable {
    private static let edgeInset = UISpacing.sm.points
    private static let controlSide = UISpacing.xl.points
    private static let iconSide = UISpacing.md.points
    private static let controlGap = UISpacing.sm.points
    private static let titleTop = (WorkspaceStyle.paneHeaderHeight - UISpacing.md.points) / 2

    public static func accessoryWidth(for pane: Pane, surfaceWidth: Double) -> Double {
        let desired = surfaceWidth >= 260 ? Self.controlSide : 0
        return min(desired, max(0, surfaceWidth - 100))
    }
    public let grip: Rect
    public let number: Rect
    public let dragTarget: Rect
    public let closeTarget: Rect
    public let closeIcon: Rect
    public let accessoryTarget: Rect
    public let previewTarget: Rect
    public let title: Rect
    /// The same inline row is used by resource tabs and navigator view choices.
    public var tabs: Rect {
        Rect(
            dragTarget.x, dragTarget.y + 1,
            dragTarget.width, min(PaneTabsLayout.rowHeight, dragTarget.height - UISpacing.xxs.points))
    }

    public init(surface: Rect, accessoryWidth: Double = 0, showsPreview: Bool = false) {
        let side = min(Self.controlSide, max(0, surface.width - 2 * Self.edgeInset))
        let controlY = surface.y + (WorkspaceStyle.paneHeaderHeight - side) / 2
        closeTarget = Rect(surface.x + surface.width - Self.edgeInset - side, controlY, side, side)
        closeIcon = closeTarget.inset(max(0, (side - Self.iconSide) / 2))
        accessoryTarget = Rect(
            max(surface.x, closeTarget.x - Self.controlGap - accessoryWidth), controlY,
            accessoryWidth, side)
        let previewWidth = showsPreview && surface.width >= 100 ? side : 0
        let previewRight = accessoryTarget.x - (accessoryWidth > 0 ? Self.controlGap : 0)
        previewTarget = Rect(previewRight - previewWidth, controlY, previewWidth, side)
        let trailing = previewWidth > 0 ? previewTarget.x - Self.controlGap : accessoryTarget.x
        let leading = surface.x + Self.edgeInset
        let width = max(0, trailing - leading)
        let numberWidth = min(UISpacing.lg.points, width)
        let gripInset = UISpacing.xxs.points
        grip = Rect(leading, surface.y + gripInset, min(Self.controlSide - UISpacing.xs.points, width - numberWidth),
            WorkspaceStyle.paneHeaderHeight - 2 * gripInset)
        number = Rect(grip.x + grip.width, grip.y, numberWidth, grip.height)
        dragTarget = Rect(number.x + number.width, grip.y, width - grip.width - number.width, grip.height)
        let titleX = min(surface.x + WorkspaceStyle.paneTitleInset, trailing)
        title = Rect(
            titleX, surface.y + Self.titleTop,
            max(0, trailing - titleX),
            WorkspaceStyle.paneHeaderHeight - Self.titleTop)
    }
}
