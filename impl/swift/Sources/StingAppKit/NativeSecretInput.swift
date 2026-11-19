import AppKit
import StingRender

/// Secure editing remains NSSecureTextField's job. The optional visible field
/// exists only for an explicit reveal and is emptied whenever it is hidden.
@MainActor package final class NativeSecretInput: NSObject, NSTextFieldDelegate {
    package let secure: NSSecureTextField
    package let visible = NSTextField()
    private weak var host: NSView?
    package private(set) var revealed = false
    private var hidden = true
    private var editable = true
    private var rect = Rect(0, 0, 0, 0)
    private var selection = NSRange(location: 0, length: 0)
    package var changed: ((String) -> Void)?
    package var focusChanged: ((Bool) -> Void)?
    package var command: ((Selector, NSTextView) -> Bool)?
    package var active: NSTextField { revealed ? visible : secure }
    package var focused: Bool { active.currentEditor() != nil }
    package var value: String {
        get { secure.stringValue }
        set {
            secure.stringValue = newValue
            synchronizeVisible()
        }
    }
    package init(
        in host: NSView, secure: NSSecureTextField = NSSecureTextField(), label: String,
        placeholder: String
    ) {
        self.secure = secure
        self.host = host
        super.init()
        for field in [secure, visible] {
            field.isBordered = false
            field.isBezeled = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.font = .systemFont(ofSize: 13)
            field.delegate = self
            field.placeholderString = placeholder
            field.setAccessibilityLabel(label)
            if field.superview !== host { host.addSubview(field) }
            field.isHidden = true
            field.setAccessibilityElement(false)
        }
    }
    package func place(in rect: Rect, hidden: Bool, enabled: Bool = true) {
        self.rect = rect
        self.hidden = hidden
        editable = enabled
        if hidden {
            if focused { host?.window?.makeFirstResponder(host) }
            revealed = false
        }
        synchronizeVisible()
        let ink = DesktopAppearance.shared.value.theme.resolve(enabled ? .text : .muted)
        for field in [secure, visible] {
            field.isHidden = hidden || field !== active
            field.setAccessibilityElement(!field.isHidden)
            field.isEditable = enabled
            field.isSelectable = enabled
            field.frame = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            field.textColor = NSColor(calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: 1)
        }
    }
    private func synchronizeVisible() {
        let text = revealed && !hidden ? secure.stringValue : ""
        guard visible.stringValue != text else { return }
        visible.stringValue = text
        if let editor = visible.currentEditor() as? NSTextView {
            let range = editor.selectedRange()
            editor.string = text
            editor.setSelectedRange(clamped(range, to: text))
        }
    }
    private func clamped(_ range: NSRange, to value: String) -> NSRange {
        let length = value.utf16.count,
            location = min(length, range.location == NSNotFound ? length : range.location)
        return NSRange(location: location, length: min(range.length, length - location))
    }
    package func toggle() {
        guard !hidden, editable else { return }
        if let editor = active.currentEditor() as? NSTextView {
            selection = editor.selectedRange()
            editor.unmarkText()
        }
        host?.window?.makeFirstResponder(host)
        revealed.toggle()
        place(in: rect, hidden: false, enabled: editable)
        focus()
        (active.currentEditor() as? NSTextView)?.setSelectedRange(clamped(selection, to: value))
    }
    package func focus() { if !hidden, editable { host?.window?.makeFirstResponder(active) } }
    package func reset() {
        if focused { host?.window?.makeFirstResponder(host) }
        revealed = false
        secure.stringValue = ""
        visible.stringValue = ""
        selection = NSRange(location: 0, length: 0)
        place(in: rect, hidden: hidden, enabled: editable)
    }
    package func controlTextDidChange(_ notification: Notification) {
        if notification.object as AnyObject? === visible {
            secure.stringValue = visible.stringValue
        }
        changed?(value)
    }
    package func controlTextDidBeginEditing(_ notification: Notification) { focusChanged?(true) }
    package func controlTextDidEndEditing(_ notification: Notification) {
        if let editor = host?.window?.fieldEditor(false, for: active) as? NSTextView {
            selection = editor.selectedRange()
        }
        focusChanged?(false)
    }
    package func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector)
        -> Bool
    {
        selection = textView.selectedRange()
        return command?(selector, textView) ?? false
    }
}
