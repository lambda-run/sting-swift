/// Commands operate on the focused resource pane, or its last focused group.
public enum TabCommand: String, CaseIterable, Sendable {
    case next = "tab.next"
    case previous = "tab.previous"
    case close = "tab.close"
    case keep = "tab.keep"
    case toggle = "tab.toggle"
    case horizontal = "tab.horizontal"
    case vertical = "tab.vertical"
    case openViews = "tab.openViews"
    public static var definitions: [CommandDefinition] {
        [
            .init(.init(rawValue: next.rawValue), "Next Tab", .global, "ctrl+tab"),
            .init(.init(rawValue: previous.rawValue), "Previous Tab", .global, "ctrl+shift+tab"),
            .init(.init(rawValue: close.rawValue), "Close Tab", .global, "cmd+alt+w"),
            .init(.init(rawValue: keep.rawValue), "Keep Preview Tab"),
            .init(.init(rawValue: toggle.rawValue), "Show Tabs"),
            .init(.init(rawValue: horizontal.rawValue), "Tabs: Horizontal"),
            .init(.init(rawValue: vertical.rawValue), "Tabs: Vertical"),
            .init(.init(rawValue: openViews.rawValue), "Navigation: Open Views"),
        ]
    }
}
