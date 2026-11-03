/// Tokens in the user-editable shortcut grammar. Printable keys remain text.
public enum KeyModifier:String,CaseIterable,Sendable {
    case command="cmd", control="ctrl", option="alt", shift
    public init?(token:String) {
        switch token.lowercased() {
        case "cmd","command":self = .command
        case "ctrl","control":self = .control
        case "alt","option":self = .option
        case "shift":self = .shift
        default:return nil
        }
    }
}
public enum NamedKey:String,CaseIterable,Sendable {
    case escape, `return`, tab, up, down, left, right, space, backspace
    public init?(token:String) {
        switch token.lowercased() {
        case "esc":self = .escape
        case "enter":self = .return
        default:self.init(rawValue:token.lowercased())
        }
    }
}
