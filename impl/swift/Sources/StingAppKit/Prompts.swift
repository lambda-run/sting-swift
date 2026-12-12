import AppKit
import StingRender
import StingProtocol
import OneShotUI

@MainActor private final class PromptField: NSTextField {
    package var focusChanged: (() -> Void)?
    package override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { focusChanged?() }
        return result
    }
    package override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { focusChanged?() }
        return result
    }
}

@MainActor package final class TextPromptWindow: SurfaceWindowController, NSTextFieldDelegate {
    private enum Focus { case field, cancel, apply }
    private let field = PromptField()
    private let fieldLabel: String
    private let allowsEmpty: Bool
    private let submit: (String) -> Void
    private var invalid = false
    private var resolved = false
    private var focus = Focus.field
    package override var isDialog: Bool { true }
    private var canSubmit: Bool {
        allowsEmpty || !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    package init(
        title: String, initial: String, fieldLabel: String = "Name", allowsEmpty: Bool = false,
        submit: @escaping (String) -> Void
    ) throws {
        self.submit = submit
        self.fieldLabel = fieldLabel
        self.allowsEmpty = allowsEmpty
        try super.init(title: title, width: 480, height: 256)
        textInput(field)
        field.stringValue = initial
        field.delegate = self
        field.setAccessibilityLabel(fieldLabel)
        field.focusChanged = { [weak self] in self?.surface.needsDisplay = true }
        surface.keyAction = { [weak self] event in self?.key(event) ?? false }
    }
    package required init?(coder: NSCoder) { fatalError() }
    package override func showWindow(_ sender: Any?) {
        if window?.isVisible != true {
            resolved = false
            invalid = false
            focus = .field
        }
        super.showWindow(sender)
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }
    package override func render(_ list: inout DisplayList, width: Double, height: Double) {
        let layout = UIDialogLayout(width: width, height: height, labels: ["Cancel", "Apply"])
        let help =
            invalid
            ? "Enter some text before applying."
            : (allowsEmpty
                ? "Leave blank to clear the value. Return applies; Escape cancels."
                : "Return applies. Escape cancels.")
        let focused =
            field.currentEditor() != nil && window?.firstResponder === field.currentEditor()
        let input = UIControls.labeledField(
            fieldLabel, text: field.stringValue, help: help, in: layout.body,
            state: focused ? .focused : .normal, invalid: invalid, nativeEditor: true, into: &list)
        field.frame = NSRect(
            x: input.editor.x, y: input.editor.y, width: input.editor.width,
            height: input.editor.height)
        list.hits.append(
            HitRegion(
                input.help, .feedbackStatus, help,
                accessibility: .init(label: invalid ? "Invalid input" : "Input help")))
        list.commands.append(.line(24, layout.footer.y, width - 24, layout.footer.y, 0.5, .line))
        button(
            &list, layout.actions[0], "Cancel", .cancel, enabled: !resolved,
            focused: focus == .cancel)
        button(
            &list, layout.actions[1], "Apply", .apply, primary: true,
            enabled: canSubmit && !resolved, focused: focus == .apply)
    }
    package override func handle(_ hit: HitRegion) {
        guard !resolved else { return }
        if hit.action == .apply { finish() } else if hit.action == .cancel { close() }
    }
    private func cycleFocus(backward: Bool) {
        let stops: [Focus] = [.field, .cancel] + (canSubmit ? [.apply] : [])
        let current = stops.firstIndex(of: focus) ?? 0
        focus = stops[(current + (backward ? stops.count - 1 : 1)) % stops.count]
        window?.makeFirstResponder(focus == .field ? field : surface)
        invalidate()
    }
    private func key(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        if event.keyCode == 48 {
            cycleFocus(backward: event.modifierFlags.contains(.shift))
            return true
        }
        if event.keyCode == 53 {
            close()
            return true
        }
        if event.keyCode == 36 || event.keyCode == 49 {
            if focus == .cancel { close() } else { finish() }
            return true
        }
        return false
    }
    package func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector)
        -> Bool
    {
        if command == #selector(NSResponder.insertNewline(_:)) {
            finish()
            return true
        }
        if command == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        if command == #selector(NSResponder.insertTab(_:))
            || command == #selector(NSResponder.insertBacktab(_:))
        {
            focus = .field
            cycleFocus(backward: command == #selector(NSResponder.insertBacktab(_:)))
            return true
        }
        return false
    }
    package func controlTextDidChange(_ notification: Notification) {
        invalid = false
        focus = .field
        invalidate()
    }
    package func controlTextDidBeginEditing(_ notification: Notification) {
        focus = .field
        invalidate()
    }
    package func controlTextDidEndEditing(_ notification: Notification) {
        invalid = !canSubmit
        invalidate()
    }
    private func finish() {
        guard !resolved else { return }
        guard canSubmit else {
            invalid = true
            window?.makeFirstResponder(field)
            invalidate()
            return
        }
        resolved = true
        let value = field.stringValue
        close()
        submit(value)
    }
    package override func windowWillClose(_ notification: Notification) {
        resolved = true
        super.windowWillClose(notification)
    }
}

@MainActor package final class NoticeWindow: SurfaceWindowController {
    package let message: String
    private let choices: [String]
    private let selected: (Int) -> Void
    private let destructiveIndex: Int?
    private let confirmationKeys: ConfirmationKeys?
    private let removal: RemovalPrompt?
    private var removalPreview: RemovalPreview?
    private var reviewingRemoval = false
    private let preformatted: Bool
    private var scrollOffset = 0.0
    private var focusedIndex: Int?
    private var resolved = false
    private var cachedWidth: Double?
    private var cachedContent: UIDialogContent?
    package override var isDialog: Bool { true }
    private var shortcuts: [String?] {
        choices.indices.map { index in
            guard let keys = confirmationKeys else { return nil }
            return index == keys.affirmative
                ? keys.affirmativeKey : (index == keys.negative ? keys.negativeKey : nil)
        }
    }
    package init(
        title: String, message: String, choices: [String] = ["Close"], destructiveIndex: Int? = nil,
        confirmationKeys: ConfirmationKeys? = nil, removal: RemovalPrompt? = nil,
        preformatted: Bool = false, selected: @escaping (Int) -> Void = { _ in }
    ) throws {
        self.message = message
        self.choices = choices
        self.selected = selected
        self.destructiveIndex = destructiveIndex
        self.confirmationKeys = confirmationKeys
        self.removal = removal
        self.removalPreview = removal.map(RemovalPreview.init)
        self.preformatted = preformatted
        let width = removal == nil ? (preformatted ? 760.0 : 560.0) : 460.0
        let shortcuts = choices.indices.map { index in
            confirmationKeys.flatMap {
                index == $0.affirmative
                    ? $0.affirmativeKey : (index == $0.negative ? $0.negativeKey : nil)
            }
        }
        let minimum = UIDialogLayout(
            width: width, height: 0, labels: choices, shortcuts: shortcuts,
            hasFootnote: removal != nil,
            minimumBodyHeight: removal.map {
                min(320, max(96, Double($0.rootIDs.count) * 28 + 16
                    + Double(MarkdownRenderer.wrap($0.consequence, width: width - 48, size: 12).count) * 18))
            } ?? 112
        ).minimumHeight
        try super.init(title: title, width: width, height: max(minimum, preformatted ? 540 : 264))
        resetFocus()
        surface.pixelScrollAction = { [weak self] pixels in self?.scroll(pixels) }
        surface.keyAction = { [weak self] event in self?.key(event) ?? false }
    }
    package required init?(coder: NSCoder) { fatalError() }
    private func resetFocus() {
        reviewingRemoval = false
        focusedIndex =
            confirmationKeys.map(\.negative).flatMap { choices.indices.contains($0) ? $0 : nil }
            ?? choices.indices.first { $0 != destructiveIndex } ?? choices.indices.first
    }
    package override func showWindow(_ sender: Any?) {
        if window?.isVisible != true {
            resolved = false
            resetFocus()
        }
        super.showWindow(sender)
        window?.makeFirstResponder(surface)
    }
    private func layout(width: Double, height: Double) -> UIDialogLayout {
        UIDialogLayout(
            width: width, height: height, labels: choices, shortcuts: shortcuts,
            hasFootnote: removal != nil)
    }
    private func content(width: Double) -> UIDialogContent {
        if cachedWidth == width, let cachedContent { return cachedContent }
        let content = UIDialogContent(
            message, width: width, format: preformatted ? .code : .markdown)
        cachedWidth = width
        cachedContent = content
        return content
    }
    private func contentHeight(width: Double) -> Double {
        removalPreview?.tree.totalHeight ?? content(width: width).height
    }
    package override func render(_ list: inout DisplayList, width: Double, height: Double) {
        let geometry = layout(width: width, height: height), body = geometry.body
        scrollOffset = geometry.clampedScroll(
            scrollOffset, contentHeight: contentHeight(width: body.width))
        let spoken = removal.map { prompt in
            prompt.resources.filter { prompt.rootIDs.contains($0.id) }.map(\.title).joined(separator: ", ")
                + ". " + prompt.consequence
        } ?? message
        list.hits.append(
            HitRegion(body, .feedbackStatus, spoken, accessibility: .init(label: "Dialog message")))
        if removal != nil {
            list.commands.append(.clip(body))
            removalPreview?.draw(in: body, at: ProcessInfo.processInfo.systemUptime, into: &list)
            list.commands.append(.unclip)
            list.text(
                "⌘Z to undo", geometry.footnote.x, geometry.footnote.y, geometry.footnote.width,
                size: 10, ink: .muted)
        } else {
            content(width: body.width).draw(in: body, scroll: scrollOffset, into: &list)
        }
        list.commands.append(
            .line(24, geometry.footer.y, width - 24, geometry.footer.y, 0.5, .line))
        for index in choices.indices {
            let variant: UIControls.Variant =
                destructiveIndex == index
                ? .destructive : (destructiveIndex == nil && index == 0 ? .primary : .secondary)
            button(
                &list, geometry.actions[index], choices[index], .choice, value: String(index),
                enabled: !resolved,
                accessibilityLabel: choices[index]
                    + (shortcuts[index].map { ", keyboard " + $0 } ?? ""), variant: variant,
                focused: focusedIndex == index, shortcut: shortcuts[index])
        }
    }
    private func key(_ event: NSEvent) -> Bool {
        guard !resolved, event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        if let choice = confirmationKeys?.choice(for: event.charactersIgnoringModifiers ?? "") {
            if !event.isARepeat { choose(choice) }
            return true
        }
        if event.keyCode == 53 {
            close()
            return true
        }
        if reviewingRemoval, removalPreview != nil, event.keyCode != 48 {
            let navigation: UIVirtualTree.Key?
            switch event.keyCode {
            case 125: navigation = .down
            case 126: navigation = .up
            case 123: navigation = .left
            case 124: navigation = .right
            case 115: navigation = .home
            case 119: navigation = .end
            case 121: navigation = .pageDown
            case 116: navigation = .pageUp
            case 36, 49: navigation = .enter
            default: navigation = nil
            }
            if let navigation {
                removalPreview?.key(navigation, at: ProcessInfo.processInfo.systemUptime)
                invalidate()
                return true
            }
        }
        if event.keyCode == 48 || event.keyCode == 123 || event.keyCode == 124 {
            reviewingRemoval = false
            guard !choices.isEmpty else { return true }
            let backward =
                event.keyCode == 123
                || (event.keyCode == 48 && event.modifierFlags.contains(.shift))
            focusedIndex =
                ((focusedIndex ?? 0) + (backward ? choices.count - 1 : 1)) % choices.count
            invalidate()
            return true
        }
        if event.keyCode == 36 || event.keyCode == 49 {
            if !event.isARepeat, let index = focusedIndex { choose(index) }
            return true
        }
        if event.keyCode == 121 || event.keyCode == 116 {
            scroll((event.keyCode == 121 ? 1 : -1) * max(40, surface.bounds.height / 2))
            return true
        }
        if event.keyCode == 115 || event.keyCode == 119 {
            scroll(
                event.keyCode == 115
                    ? -Double.greatestFiniteMagnitude : Double.greatestFiniteMagnitude)
            return true
        }
        if event.keyCode == 125 || event.keyCode == 126 {
            scroll(event.keyCode == 125 ? 40 : -40)
            return true
        }
        return false
    }
    package override func scroll(_ delta: Double) {
        if removalPreview != nil {
            removalPreview?.scroll(delta, at: ProcessInfo.processInfo.systemUptime)
            invalidate()
            return
        }
        let geometry = layout(width: surface.bounds.width, height: surface.bounds.height)
        scrollOffset = geometry.clampedScroll(
            scrollOffset + delta, contentHeight: contentHeight(width: geometry.body.width))
        invalidate()
    }
    private func choose(_ index: Int) {
        guard !resolved, choices.indices.contains(index) else { return }
        resolved = true
        // Approval owners resolve their continuation from this callback. Keep it
        // before close so didClose cannot resolve an accepted request as Cancel.
        selected(index)
        close()
    }
    package override func handle(_ hit: HitRegion) {
        if hit.action == .choose,
            removalPreview?.activate(hit.value, at: ProcessInfo.processInfo.systemUptime) == true {
            reviewingRemoval = true
            invalidate()
            return
        }
        if hit.action == .choice, let index = Int(hit.value) { choose(index) }
    }
    package override func windowWillClose(_ notification: Notification) {
        resolved = true
        super.windowWillClose(notification)
    }
}
