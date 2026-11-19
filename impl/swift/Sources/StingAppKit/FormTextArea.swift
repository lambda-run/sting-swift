import AppKit
import StingRender

@MainActor private final class FormEditor: NSTextView {
    package var placeholder = ""
    package var submit: (() -> Void)?
    package var dismiss: (() -> Void)?
    package var focusChanged: ((Bool) -> Void)?
    package override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { focusChanged?(true) }
        return result
    }
    package override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { focusChanged?(false) }
        return result
    }
    package override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        NSAttributedString(
            string: placeholder,
            attributes: [
                .font: font ?? NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.placeholderTextColor,
            ]
        )
        .draw(
            in: NSRect(
                x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
                y: textContainerInset.height, width: bounds.width - 8, height: bounds.height))
    }
    package override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 36,
            event.modifierFlags.intersection([.command, .control, .option]) == .command, let submit
        {
            submit()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    package override func cancelOperation(_ sender: Any?) {
        if let dismiss { dismiss() } else { super.cancelOperation(sender) }
    }
}

/// Shared native adapter for the library textarea. The GPU owns its label,
/// border and help; AppKit owns real selection, undo, scrolling and text input.
@MainActor package final class FormTextArea: NSObject, NSTextViewDelegate {
    package let scroll = NSScrollView()
    private let editor = FormEditor()
    private var font = NSFont.systemFont(ofSize: 13)
    private var placedInk: Ink?
    private var hasFocus = false
    package var textView: NSTextView { editor }
    package var command: ((Selector) -> Bool)?
    package var changed: (() -> Void)?
    package var focusChanged: (() -> Void)?
    package var submit: (() -> Void)? { didSet { editor.submit = submit } }
    package var dismiss: (() -> Void)? { didSet { editor.dismiss = dismiss } }
    package var text: String {
        get { editor.string }
        set {
            editor.string = newValue
            normalizeTypography()
            editor.needsDisplay = true
        }
    }
    package var focused: Bool { hasFocus }
    package static func placeholder(for editor: NSTextView) -> String? {
        (editor as? FormEditor)?.placeholder
    }
    package init(in view: NSView, label: String, placeholder: String) {
        super.init()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        editor.isRichText = false
        editor.drawsBackground = false
        editor.font = font
        editor.textContainerInset = NSSize(width: 0, height: 2)
        editor.textContainer?.lineFragmentPadding = 0
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.minSize = .zero
        editor.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.placeholder = placeholder
        editor.setAccessibilityLabel(label)
        editor.delegate = self
        editor.focusChanged = { [weak self] focused in
            self?.hasFocus = focused
            self?.focusChanged?()
        }
        scroll.documentView = editor
        view.addSubview(scroll)
    }
    package func place(
        in rect: Rect, enabled: Bool = true, hidden: Bool = false, fontSize: Double = 13,
        ink suppliedInk: Ink? = nil
    ) {
        guard fontSize.isFinite, fontSize > 0 else { return }
        scroll.isHidden = hidden
        scroll.frame = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        editor.frame.size.width = scroll.contentSize.width
        editor.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        editor.isEditable = enabled
        editor.isSelectable = enabled
        if font.pointSize != fontSize {
            font = NSFont.systemFont(ofSize: fontSize)
            editor.font = font
            normalizeTypography()
        }
        let ink =
            suppliedInk ?? DesktopAppearance.shared.value.theme.resolve(enabled ? .text : .muted)
        if placedInk != ink {
            placedInk = ink
            editor.textColor = NSColor(
                calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: ink.a)
            editor.insertionPointColor = editor.textColor ?? .labelColor
        }
    }
    private func normalizeTypography() {
        // AppKit substitutes emoji fonts into text storage during layout. A
        // replacement or paste must return to this plain textarea's font rather
        // than inherit the emoji font's very wide space character.
        if let storage = editor.textStorage {
            storage.addAttribute(
                .font, value: font, range: NSRange(location: 0, length: storage.length))
        }
        var attributes = editor.typingAttributes
        attributes[.font] = font
        editor.typingAttributes = attributes
    }
    package func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        command?(commandSelector) ?? false
    }
    package func textDidChange(_ notification: Notification) {
        normalizeTypography()
        changed?()
    }
    package func textDidBeginEditing(_ notification: Notification) { focusChanged?() }
    package func textDidEndEditing(_ notification: Notification) { focusChanged?() }
}
