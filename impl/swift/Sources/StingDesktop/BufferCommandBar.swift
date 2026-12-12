import AppKit
import OneShotUIAppKit
import StingAppKit
import StingRender

@MainActor final class BufferCommandBar: NSView {
    private static let instructions = "Enter to run · Esc to cancel"
    private lazy var input = NativeTextInput(
        in: self, id: "buffer.command", label: "Buffer command", placeholder: "")
    private let hint = NSTextField(labelWithString: instructions)
    var submit: ((String) -> Void)?
    var cancel: (() -> Void)?
    private var hasError = false
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        input.changed = { [weak self] in self?.clearError() }
        input.command = { [weak self] selector in
            guard let self, !self.input.isComposing else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                self.submit?(self.input.text)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                self.cancel?()
                return true
            default: return false
            }
        }
        hint.font = .systemFont(ofSize: 11)
        addSubview(hint)
    }
    required init?(coder: NSCoder) { fatalError() }

    func begin() {
        input.synchronize(":", selection: NSRange(location: 1, length: 0))
        isHidden = false
        clearError()
        input.focus()
    }
    private func clearError() {
        hint.stringValue = Self.instructions
        hasError = false
        refreshAppearance()
    }
    func showError(_ message: String) {
        hint.stringValue = message
        hasError = true
        refreshAppearance()
    }
    override func layout() {
        super.layout()
        refreshAppearance()
    }
    func refreshAppearance() {
        let theme = DesktopAppearance.shared.value.theme
        func color(_ ink: Ink) -> NSColor {
            let value = theme.resolve(ink)
            return NSColor(calibratedRed: value.r, green: value.g, blue: value.b, alpha: value.a)
        }
        layer?.backgroundColor = color(.panel).cgColor
        let hintWidth = min(340, max(0, bounds.width * 0.55))
        input.place(
            Rect(10, 6, max(30, bounds.width - hintWidth - 30), 20),
            font: 12, mono: true, ink: theme.resolve(.text), hidden: false)
        hint.frame = NSRect(x: bounds.width - hintWidth - 10, y: 8, width: hintWidth, height: 16)
        hint.textColor = color(hasError ? .danger : .muted)
    }
}
