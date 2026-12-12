import StingAppKit
import AppKit
import OneShotUI

/// A genuine AppKit editor; completion chrome remains in the shared renderer.
@MainActor final class UILibraryGhostInput: NSObject, NSTextFieldDelegate {
    let field = NSTextField()
    private weak var host: NSView?
    var changed: (() -> Void)?
    var focusChanged: ((Bool) -> Void)?
    var command: ((Selector) -> Bool)?
    var geometryChanged: (() -> Void)?
    var editor: NSTextView? { field.currentEditor() as? NSTextView }
    var focused: Bool { editor != nil }
    var text: String { editor?.string ?? field.stringValue }
    init(in host: NSView, value: String) {
        self.host = host
        super.init()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = "Write a message"
        field.stringValue = value
        field.delegate = self
        field.setAccessibilityIdentifier("ghost.text.input")
        field.setAccessibilityLabel("Message with suggestions")
        host.addSubview(field)
        NotificationCenter.default.addObserver(
            self, selector: #selector(selectionChanged(_:)),
            name: NSTextView.didChangeSelectionNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(boundsChanged(_:)), name: NSView.boundsDidChangeNotification,
            object: nil)
    }
    @objc private func selectionChanged(_ notification: Notification) {
        guard let editor, notification.object as AnyObject? === editor else { return }
        changed?()
        geometryChanged?()
    }
    @objc private func boundsChanged(_ notification: Notification) {
        guard let clip = editor?.enclosingScrollView?.contentView,
            notification.object as AnyObject? === clip
        else { return }
        geometryChanged?()
    }
    func place(_ rect: Rect, font: Double, hidden: Bool) {
        if hidden, focused {
            changed?()
            host?.window?.makeFirstResponder(host)
        }
        field.isHidden = hidden
        let frame = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        if field.frame != frame { field.frame = frame }
        if field.font.map({ Double($0.pointSize) }) != font {
            field.font = .systemFont(ofSize: font)
            editor?.font = field.font
        }
        editor?.enclosingScrollView?.contentView.postsBoundsChangedNotifications = true
    }
    func focus() { if !field.isHidden { host?.window?.makeFirstResponder(field) } }
    func synchronize(_ value: String) {
        guard text != value else { return }
        field.stringValue = value
        if let editor {
            editor.string = value
            editor.setSelectedRange(NSRange(location: value.utf16.count, length: 0))
        }
    }
    func accept(_ value: String) {
        focus()
        if let editor {
            let range = NSRange(location: 0, length: editor.string.utf16.count)
            if editor.shouldChangeText(in: range, replacementString: value) {
                editor.replaceCharacters(in: range, with: value)
                editor.didChangeText()
            }
            field.stringValue = editor.string
            editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        } else if field.stringValue != value {
            field.stringValue = value
        }
    }
    func horizontalScroll(layout: UIGhostTextInput.Layout, prefixAdvance: Double, scale: Double)
        -> Double
    {
        guard let host else { return 0 }
        guard let editor, let manager = editor.layoutManager, let container = editor.textContainer
        else {
            let nativeOrigin = field.cell?.titleRect(forBounds: field.bounds).minX ?? 0
            return -nativeOrigin
        }
        manager.ensureLayout(for: container)
        // AppKit owns shaping and horizontal scrolling. Its zero-length end
        // selection yields the same insertion location used by the native caret.
        let caret = editor.firstRect(
            forCharacterRange: NSRange(location: editor.string.utf16.count, length: 0),
            actualRange: nil)
        guard let window = host.window, caret.minX.isFinite, caret.width.isFinite else { return 0 }
        let point = host.convert(window.convertPoint(fromScreen: caret.origin), from: nil)
        return layout.editor.x + prefixAdvance * scale - point.x
    }
    func controlTextDidChange(_ notification: Notification) { changed?() }
    func controlTextDidBeginEditing(_ notification: Notification) {
        editor?.isAutomaticTextCompletionEnabled = false
        focusChanged?(true)
        changed?()
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        changed?()
        focusChanged?(false)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool
    { command?(selector) ?? false }
}
