/// Shared by shortcut registration and the desktop's pane layout adapter.
public enum PaneResizeCommand: String, CaseIterable, Sendable {
    case left = "pane.resize.left"
    case right = "pane.resize.right"
    case up = "pane.resize.up"
    case down = "pane.resize.down"
    public var horizontal: Bool { self == .left || self == .right }
    public var points: Double { self == .left || self == .up ? -32 : 32 }
    public static var definitions: [CommandDefinition] {
        allCases.map { value in
            let direction = String(value.rawValue.split(separator: ".").last!)
            return CommandDefinition(
                CommandID(rawValue: value.rawValue), "Move Pane Divider " + direction.capitalized,
                .global, "cmd+ctrl+" + direction)
        }
    }
}
