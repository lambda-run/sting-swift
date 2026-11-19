import AppKit
import StingRender

/// The shared search renderer owns chrome; AppKit owns editing, Unicode,
/// selection and input methods. Synchronization preserves an unchanged editor.
@MainActor package final class NativeSearchInput: NSObject, NSTextFieldDelegate {
    package let field = NSTextField()
    private weak var host: NSView?
    package var changed: ((String) -> Void)?
    package var focusChanged: ((Bool) -> Void)?
    package var command: ((Selector) -> Bool)?
    package var focused: Bool { field.currentEditor() != nil }
    package var text: String {
        get { field.stringValue }
        set {
            guard field.stringValue != newValue else { return }
            field.stringValue = newValue
            if let editor = field.currentEditor() as? NSTextView {
                editor.string = newValue
                editor.setSelectedRange(NSRange(location: newValue.utf16.count, length: 0))
            }
        }
    }
    package init(in host: NSView, label: String, placeholder: String) {
        self.host = host
        super.init()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = placeholder
        field.delegate = self
        field.setAccessibilityLabel(label)
        host.addSubview(field)
    }
    package func place(in rect: Rect, hidden: Bool) {
        if hidden, focused { host?.window?.makeFirstResponder(host) }
        field.isHidden = hidden
        field.frame = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        let color = DesktopAppearance.shared.value.theme.resolve(.text)
        field.textColor = NSColor(calibratedRed: color.r, green: color.g, blue: color.b, alpha: 1)
    }
    package func focus() { if !field.isHidden { host?.window?.makeFirstResponder(field) } }
    package func remove() {
        if focused { host?.window?.makeFirstResponder(host) }
        field.removeFromSuperview()
    }
    package func controlTextDidChange(_ notification: Notification) { changed?(field.stringValue) }
    package func controlTextDidBeginEditing(_ notification: Notification) { focusChanged?(true) }
    package func controlTextDidEndEditing(_ notification: Notification) { focusChanged?(false) }
    package func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector)
        -> Bool
    { command?(selector) ?? false }
}
