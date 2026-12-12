/// Workspace commands that are also available from source normal mode.
public enum NavigationShortcut: String, CaseIterable, Sendable {
    case paneLeft = "pane.select.left", paneDown = "pane.select.down"
    case paneUp = "pane.select.up", paneRight = "pane.select.right"
    case paneNext = "pane.select.next", panePrevious = "pane.select.previous"
    case paneLast = "pane.select.last", paneZoom = "pane.zoom"
    case alternateBuffer = "tab.alternate"
    case halfPageDown = "viewport.halfPageDown", halfPageUp = "viewport.halfPageUp", center = "viewport.center"
    case jumpBack = "source.jump.back", jumpForward = "source.jump.forward"

    private var binding: (String, String) {
        switch self {
        case .paneLeft: ("Focus Pane Left", "ctrl+w h")
        case .paneDown: ("Focus Pane Below", "ctrl+w j")
        case .paneUp: ("Focus Pane Above", "ctrl+w k")
        case .paneRight: ("Focus Pane Right", "ctrl+w l")
        case .paneNext: ("Focus Next Pane (Ctrl-W Prefix)", "ctrl+w w")
        case .panePrevious: ("Focus Previous Pane", "ctrl+w shift+w")
        case .paneLast: ("Focus Last Active Pane", "ctrl+w p")
        case .paneZoom: ("Toggle Pane Zoom", "ctrl+w z")
        case .alternateBuffer: ("Switch to Alternate Buffer", "ctrl+^")
        case .halfPageDown: ("Scroll Half Page Down", "ctrl+d")
        case .halfPageUp: ("Scroll Half Page Up", "ctrl+u")
        case .center: ("Center Current Position", "z z")
        case .jumpBack: ("Jump Back", "ctrl+o")
        case .jumpForward: ("Jump Forward", "ctrl+i")
        }
    }

    static let definitions = allCases.map { shortcut in
        let (title, key) = shortcut.binding
        let scope: CommandScope = shortcut == .jumpBack || shortcut == .jumpForward ? .source : .normal
        return CommandDefinition(.init(rawValue: shortcut.rawValue), title, scope, key)
    }
}
