import AppKit
import StingAppKit
import StingRender

/// Native inline text input keeps command editing, selection and IME in AppKit.
@MainActor final class BufferCommandBar: NSView, NSTextFieldDelegate {
    private let field = NSTextField()
    private let hint = NSTextField(labelWithString: "Enter to run · Esc to cancel")
    var submit: ((String) -> Void)?
    var cancel: (() -> Void)?
    private var hasError = false
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        field.focusRingType = .none
        field.isBezeled = false
        field.drawsBackground = false
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.setAccessibilityLabel("Buffer command")
        field.delegate = self
        hint.font = .systemFont(ofSize: 11)
        refreshAppearance()
        addSubview(field)
        addSubview(hint)
    }
    required init?(coder: NSCoder) { fatalError() }

    func begin() {
        field.stringValue = ":"
        hint.stringValue = "Enter to run · Esc to cancel"
        hasError = false
        refreshAppearance()
        isHidden = false
        window?.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: 1, length: 0))
    }
    func showError(_ message: String) {
        hint.stringValue = message
        hasError = true
        refreshAppearance()
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let hintWidth = min(340, max(0, bounds.width * 0.55))
        field.frame = NSRect(
            x: 10, y: 6, width: max(30, bounds.width - hintWidth - 30), height: 20)
        hint.frame = NSRect(x: bounds.width - hintWidth - 10, y: 8, width: hintWidth, height: 16)
    }
    func refreshAppearance() {
        let theme = DesktopAppearance.shared.value.theme
        func color(_ ink: Ink) -> NSColor {
            let value = theme.resolve(ink)
            return NSColor(calibratedRed: value.r, green: value.g, blue: value.b, alpha: value.a)
        }
        layer?.backgroundColor = color(.panel).cgColor
        field.textColor = color(.text)
        hint.textColor = color(hasError ? .danger : .muted)
        if let editor = field.currentEditor() as? NSTextView {
            editor.textColor = color(.text)
            editor.insertionPointColor = color(.text)
            editor.drawsBackground = false
        }
    }
    func controlTextDidChange(_ notification: Notification) {
        hint.stringValue = "Enter to run · Esc to cancel"
        hasError = false
        refreshAppearance()
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool
    {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            submit?(field.stringValue)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            cancel?()
            return true
        default: return false
        }
    }
}
