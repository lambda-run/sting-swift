import AppKit
import StingProtocol

@MainActor
enum FocusManager {
    static var context:CommandFocus {
        guard let window=NSApp.keyWindow else { return .dialog }
        if let text=window.firstResponder as? NSTextView,text.isEditable {
            return text.identifier == .stingDocument ? .document:.textInput
        }
        if let view=window.firstResponder as? MetalWorkspaceView,view.isEditingResource { return .document }
        if window.firstResponder is NSTextField { return .textInput }
        return window.identifier == .stingWorkspace ? .workspace:.dialog
    }
    static func allows(_ command:CommandID)->Bool { CommandFocusPolicy.allows(command,in:context) }
}
