import Foundation

public enum CommandFocus: String, Sendable { case workspace, textInput, document, dialog }

/// Applies to every route into the command registry, not individual key handlers.
public enum CommandFocusPolicy {
    public static func allows(_ command: CommandID, in focus: CommandFocus) -> Bool {
        if command.isAppearanceCommand { return true }
        if command == .resetLayout || PaneFocusCommand(rawValue: command.rawValue) != nil {
            return focus != .dialog
        }
        if command == .conversation || command == .newTask { return focus != .dialog }
        if [
            CommandID.newBuffer, .newWindow, .debugCopy, .debugFPS, .palette, .settings, .keymap, .proxies, .closeWindow,
            .composer, .voiceEnable, .navigationToggle, .navigationTree, .navigationTube, .newAgent,
        ].contains(command) {
            return true
        }
        if [.split, .splitDown, .nestPane, .ungroupPane, .splitOutside, .splitOutsideDown].contains(command)
            || PaneResizeCommand(rawValue: command.rawValue) != nil {
            return focus == .workspace || focus == .document
        }
        if command == .save { return focus == .document }
        return focus == .workspace
    }
}
