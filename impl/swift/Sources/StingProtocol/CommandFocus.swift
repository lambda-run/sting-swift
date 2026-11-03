import Foundation

public enum CommandFocus:String,Sendable { case workspace,textInput,document,dialog }

/// Applies to every route into the command registry, not individual key handlers.
public enum CommandFocusPolicy {
    public static func allows(_ command:String,in focus:CommandFocus)->Bool {
        if command.hasPrefix("theme.") || command.hasPrefix("style.") || command.hasPrefix("glass.") { return true }
        if ["debug.copy","palette","settings","keymap","proxies","closeWindow","composer","voice.enable"].contains(command) { return true }
        if PaneResizeCommand(rawValue:command) != nil { return focus == .workspace || focus == .document }
        if command=="save" { return focus == .document }
        return focus == .workspace
    }
}
