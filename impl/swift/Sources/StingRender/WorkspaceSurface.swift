import OneShotUI
/// Each window or pane paints one tint layer; nested surfaces accumulate naturally.
public enum WorkspaceSurface {
    private static let borderWidth = 0.75
    public static func radius(rounded: Bool, glass: Bool) -> Double {
        rounded ? (glass ? WorkspaceStyle.glassPaneRadius : WorkspaceStyle.paneRadius) : 0
    }
    public static func window(_ rect: Rect, into list: inout DisplayList) {
        list.fill(rect, .panel)
    }
    public static func panel(_ rect: Rect, rounded: Bool, glass: Bool, into list: inout DisplayList)
    {
        let radius = radius(rounded: rounded, glass: glass)
        list.commands.append(.rounded(rect, radius, .panel))
        var border = Ink.line
        border.a = glass ? 0.60 : 0.45
        // Rounded strokes are drawn inward by the renderer. Their outer edge
        // belongs on the fill boundary, including at a zero-gap pane seam.
        list.commands.append(.roundedStroke(rect, radius, borderWidth, border))
    }
}
