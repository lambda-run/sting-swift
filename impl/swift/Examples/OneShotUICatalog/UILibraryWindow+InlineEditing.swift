import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func configureInlineEdit() {
        inlineInput = NativeSearchInput(
            in: surface, label: state.inlineEdit.inputLabel, placeholder: "")
        inlineInput.field.font = .systemFont(ofSize: 16, weight: .semibold)
        inlineInput.field.setAccessibilityIdentifier("inline.input")
        inlineInput.field.isHidden = true
        inlineInput.changed = { [weak self] _ in
            self?.synchronizeInlineDraft()
            self?.invalidate()
        }
        inlineInput.focusChanged = { [weak self] focused in
            guard let self else { return }
            if focused {
                self.state.focusedValue = "inline.input"
            } else {
                self.finishInlineEdit(save: true)
            }
            self.invalidate()
        }
        inlineInput.command = { [weak self] selector in
            guard let self,
                (self.inlineInput.field.currentEditor() as? NSTextView)?.hasMarkedText() != true
            else {
                return false
            }
            if selector == #selector(NSResponder.insertNewline(_:))
                || selector == #selector(NSResponder.cancelOperation(_:))
            {
                self.finishInlineEdit(
                    save: selector == #selector(NSResponder.insertNewline(_:)), viaKey: true)
                return true
            }
            if selector == #selector(NSResponder.insertTab(_:))
                || selector == #selector(NSResponder.insertBacktab(_:))
            {
                self.finishInlineEdit(save: true)
                self.window?.makeFirstResponder(self.surface)
                self.state.focusedValue = "inline.edit"
                self.moveFocus(backward: selector == #selector(NSResponder.insertBacktab(_:)))
                return true
            }
            return false
        }
    }
    func synchronizeInlineDraft(settled: Bool = false) {
        guard state.inlineEdit.isEditing else { return }
        let editor = inlineInput.field.currentEditor() as? NSTextView
        let composing = !settled && editor?.hasMarkedText() == true
        let text = editor?.string ?? inlineInput.text
        state.inlineEdit.updateDraft(text, isComposing: composing)
        guard !composing, text != state.inlineEdit.draft else { return }
        let selection = editor?.selectedRange()
        inlineInput.field.stringValue = state.inlineEdit.draft
        editor?.string = state.inlineEdit.draft
        if let selection {
            let count = state.inlineEdit.draft.utf16.count
            let start = min(selection.location, count)
            editor?.setSelectedRange(
                NSRange(location: start, length: min(selection.length, count - start)))
        }
    }
    func finishInlineEdit(save: Bool, viaKey: Bool = false) {
        guard state.inlineEdit.isEditing, !finishingInline else { return }
        finishingInline = true
        defer { finishingInline = false }
        if let editor = inlineInput.field.currentEditor() as? NSTextView, editor.hasMarkedText() {
            editor.unmarkText()
        }
        synchronizeInlineDraft(settled: true)
        if let accepted = state.inlineEdit.finish(
            save: save, viaKey: viaKey, at: ProcessInfo.processInfo.systemUptime)
        {
            state.inlineEdit.synchronize(value: accepted)
        }
        inlineNeedsFocus = false
        inlineInput.field.isHidden = true
        if inlineInput.focused { window?.makeFirstResponder(surface) }
        if viaKey {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.closed, self.state.inlineEdit.consumeTriggerRefocus() else {
                    return
                }
                self.state.focusedValue = "inline.edit"
                self.window?.makeFirstResponder(self.surface)
                self.invalidate()
            }
        }
        invalidate()
    }
    func placeInlineEdit(width: Double, height: Double) {
        let body = UILibrary.inlineEditBody(width: width, scroll: offset)
        guard !closed, !state.drawerOpen, !drawerPresented, state.inlineEdit.isEditing,
            body.y + body.height > UILibrary.contentTop - 8, body.y < height
        else {
            if state.inlineEdit.isEditing { finishInlineEdit(save: true) }
            if inlineInput.focused { window?.makeFirstResponder(surface) }
            inlineInput.field.isHidden = true
            return
        }
        let layout = state.inlineEdit.layout(in: body)
        let visible =
            !closed && !state.drawerOpen && !drawerPresented
            && layout.editor.y >= UILibrary.contentTop - 8
            && layout.editor.y + layout.editor.height <= height
        if !visible, state.inlineEdit.isEditing { finishInlineEdit(save: true) }
        inlineInput.place(in: layout.editorText, hidden: !visible || !state.inlineEdit.isEditing)
        let color = playgroundAppearance.theme.resolve(.text)
        inlineInput.field.textColor = NSColor(
            calibratedRed: color.r, green: color.g, blue: color.b, alpha: 1)
        if inlineNeedsFocus, visible, state.inlineEdit.isEditing {
            inlineNeedsFocus = false
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.closed, self.state.inlineEdit.isEditing,
                    !self.inlineInput.field.isHidden
                else {
                    return
                }
                self.inlineInput.focus()
                (self.inlineInput.field.currentEditor() as? NSTextView)?.selectAll(nil)
            }
        }
    }
}
