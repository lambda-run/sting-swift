/// Numbered pane opening and focus are remappable through the shared command registry.
public enum PaneFocusCommand: String, CaseIterable, Sendable {
    case first = "pane.focus.1"
    case second = "pane.focus.2"
    case third = "pane.focus.3"
    case fourth = "pane.focus.4"
    case fifth = "pane.focus.5"
    case sixth = "pane.focus.6"
    case seventh = "pane.focus.7"
    case eighth = "pane.focus.8"
    case ninth = "pane.focus.9"

    public var position: Int { Self.allCases.firstIndex(of: self)! + 1 }
    public static var definitions: [CommandDefinition] {
        allCases.map {
            CommandDefinition(
                CommandID(rawValue: $0.rawValue), "Open or Focus Pane \($0.position)", .global,
                "cmd+\($0.position)")
        }
    }
}
