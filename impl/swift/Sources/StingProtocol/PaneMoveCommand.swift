/// Vim-style directional pane rearrangement. The active pane keeps its identity.
public enum PaneMoveCommand: String, CaseIterable, Sendable {
    case left = "pane.move.left"
    case right = "pane.move.right"
    case up = "pane.move.up"
    case down = "pane.move.down"
    public var horizontal: Bool { self == .left || self == .right }
    public var positive: Bool { self == .right || self == .down }
    private var key: String {
        switch self {
        case .left: "h"
        case .right: "l"
        case .up: "k"
        case .down: "j"
        }
    }
    private var title: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .up: "Up"
        case .down: "Down"
        }
    }
    public static var definitions: [CommandDefinition] {
        allCases.map {
            CommandDefinition(
                CommandID(rawValue: $0.rawValue), "Move Pane " + $0.title, .normal,
                "ctrl+w shift+" + $0.key)
        }
    }
}
