import Foundation

public enum CommandFocus:String,Sendable { case workspace,textInput,document,dialog }

/// Applies to every route into the command registry, not individual key handlers.
public enum CommandFocusPolicy {
    public static func allows(_ command:CommandID,in focus:CommandFocus)->Bool {
        if command.isAppearanceCommand { return true }
        if [CommandID.debugCopy,.palette,.settings,.keymap,.proxies,.closeWindow,.composer,.voiceEnable].contains(command) { return true }
        if PaneResizeCommand(rawValue:command.rawValue) != nil { return focus == .workspace || focus == .document }
        if command == .save { return focus == .document }
        return focus == .workspace
    }
}
