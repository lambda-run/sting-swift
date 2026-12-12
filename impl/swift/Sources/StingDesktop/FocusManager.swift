import StingAppKit
import AppKit
import StingProtocol

@MainActor
enum FocusManager {
    static var context: CommandFocus { context(in: NSApp.keyWindow) }
    static func context(in window: NSWindow?) -> CommandFocus {
        guard let window else { return .dialog }
        if let text = window.firstResponder as? NSTextView, text.isEditable {
            return text.identifier == .stingDocument ? .document : .textInput
        }
        if let view = window.firstResponder as? NSView, view.identifier == .stingDocument {
            return .document
        }
        if let view = window.firstResponder as? MetalWorkspaceView,
            view.isEditingResource || view.documentEditor?.paneID == view.canvas.activePane {
            return .document
        }
        if window.firstResponder is NSTextField { return .textInput }
        return window.identifier == .stingWorkspace ? .workspace : .dialog
    }
    static func allows(_ command: CommandID) -> Bool {
        CommandFocusPolicy.allows(command, in: context)
    }
}
