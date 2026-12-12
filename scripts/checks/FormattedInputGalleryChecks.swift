import OneShotUIAppKit
import StingAppKit
import AppKit
import StingRender
import OneShotUICatalogSupport

@MainActor enum FormattedInputGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            var list = DisplayList(width: 920, height: 780)
            controller.render(&list, width: 920, height: 780)
            return list
        }
        func wait(_ condition: () -> Bool, line: Int = #line) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            let values = controller.surface.subviews.compactMap { $0 as? NSTextField }.filter {
                $0.delegate is NativeFormattedInput
            }.map { ($0.accessibilityLabel() ?? "Input") + ": " + $0.stringValue }
            preconditionFailure("Formatted input fixture timed out at \(line): \(values)")
        }
        controller.window?.makeKeyAndOrderFront(nil)
        controller.scroll(-100_000)
        controller.scroll(UILibrary.card(39, width: 920).y - UILibrary.contentTop + 8)
        _ = frame()
        func input(_ label: String) -> NativeFormattedInput {
            controller.surface.subviews.compactMap { $0 as? NSTextField }.first {
                $0.accessibilityLabel() == label
            }!.delegate as! NativeFormattedInput
        }
        let phone = input("Phone number"), currency = input("Amount")
        phone.focus()
        let editor = phone.field.currentEditor() as! NSTextView
        editor.insertText(
            "+44 7700 900123",
            replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await wait {
            phone.text == "7700 900123" && frame().hits.contains { $0.value == "+447700900123" }
        }
        precondition(editor.selectedRange().location == 11)
        editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.deleteBackward(nil)
        try await wait { phone.text == "7709 00123" }
        precondition(
            editor.selectedRange().location == 3,
            "Deleting a grouping space should remove the preceding digit and preserve the caret")
        editor.breakUndoCoalescing()
        editor.undoManager?.removeAllActions()
        let before = phone.text
        editor.insertText("8", replacementRange: NSRange(location: 1, length: 0))
        editor.breakUndoCoalescing()
        try await wait { phone.text != before }
        precondition(editor.undoManager?.canUndo == true)
        editor.undoManager?.undo()
        try await wait {
            phone.text == before && frame().hits.contains { $0.value == "+44770900123" }
        }
        editor.undoManager?.redo()
        try await wait {
            phone.text != before && frame().hits.contains { $0.value == "+447870900123" }
        }
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        editor.deleteForward(nil)
        try await wait {
            phone.text == "7870 00123" && frame().hits.contains { $0.value == "+44787000123" }
        }

        controller.handle(frame().hits.first { $0.action == .choosePhoneCountry }!)
        let panel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        let canvas = panel.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }.first!
        let search = canvas.subviews.compactMap { $0 as? NSTextField }.first!
        search.stringValue = "United States"
        search.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: search))
        canvas.draw()
        let option = (canvas.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel()?.contains("United States") == true }!
        precondition(option.accessibilityPerformPress())
        try await wait {
            !panel.isVisible
                && frame().hits.contains { $0.accessibility.label == "Country: United States, +1" }
        }
        precondition(phone.text.hasPrefix("(") && phone.focused)

        currency.focus()
        let amountEditor = currency.field.currentEditor() as! NSTextView
        amountEditor.insertText(
            "1,234.50",
            replacementRange: NSRange(location: 0, length: amountEditor.string.utf16.count))
        try await wait {
            currency.text == "1’234.50"
                && frame().hits.contains { $0.value == "CHF · Exact amount 1234.50" }
        }
        amountEditor.insertText(
            "-1", replacementRange: NSRange(location: 0, length: amountEditor.string.utf16.count))
        try await wait {
            currency.text == "1’234.50"
                && frame().hits.contains { $0.value.contains("positive amount") }
        }
        controller.handle(frame().hits.first { $0.action == .chooseCurrency }!)
        let currencies = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        let currencyCanvas = currencies.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }
            .first!
        currencyCanvas.draw()
        let euro = (currencyCanvas.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "EUR" }!
        precondition(euro.accessibilityPerformPress())
        try await wait {
            !currencies.isVisible && currency.text == "1.234,50"
                && frame().hits.contains { $0.value == "EUR · Exact amount 1234.50" }
        }
        precondition(currency.focused)
        let nativeEditor = currency.field.currentEditor() as! NSTextView
        nativeEditor.setMarkedText(
            "１２", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: 0, length: nativeEditor.string.utf16.count))
        precondition(nativeEditor.hasMarkedText())
        nativeEditor.insertText(
            "１２,５０", replacementRange: NSRange(location: 0, length: nativeEditor.string.utf16.count)
        )
        try await wait {
            currency.text == "12,50"
                && frame().hits.contains { $0.value == "EUR · Exact amount 12.50" }
        }
        precondition(currency.command?(#selector(NSResponder.insertTab(_:))) == true)

        controller.scroll(-100_000)
        _ = frame()
        controller.surface.draw()
        let children = controller.surface.accessibilityChildren() ?? []
        precondition(
            phone.field.isHidden && currency.field.isHidden && !phone.focused && !currency.focused)
        precondition(
            !children.contains {
                ($0 as AnyObject) === phone.field || ($0 as AnyObject) === currency.field
            })
        controller.handle(frame().hits.first { $0.value == "reset" }!)
        precondition(phone.text.isEmpty && currency.text.isEmpty)
        print(
            "Native phone/currency checks passed: paste, grouping deletion, caret, undo/redo, country search, exact amount, currency choice, invalid edits, composition, focus, scrolling and reset"
        )
    }
}
