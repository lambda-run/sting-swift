import OneShotUIAppKit
import StingAppKit
import AppKit
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor enum HierarchyGalleryChecks {
    static func run(_ controller: UILibraryWindow, copied: () -> String?) async throws {
        func frame() -> DisplayList {
            controller.surface.draw(controller.surface.bounds)
            var l = DisplayList(width: 920, height: 780)
            controller.render(&l, width: 920, height: 780)
            return l
        }
        func jump(_ card: Int) {
            GalleryCheckSupport.jump(controller, card: card, width: 920, frame: frame)
        }
        func hit(_ value: String) -> HitRegion {
            guard let h = frame().hits.first(where: { $0.value == value }) else {
                preconditionFailure("Missing hierarchy hit: \(value)")
            }
            return h
        }
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber,
                modifiers: flags)
        }
        func wait(line: Int = #line, _ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Hierarchy transition did not settle at check line \(line)")
        }
        func field(_ label: String) -> NSTextField {
            controller.surface.subviews.compactMap { $0 as? NSTextField }.first {
                $0.accessibilityLabel() == label
            }!
        }
        func change(_ field: NSTextField, _ text: String) {
            field.stringValue = text
            (field.delegate as! NativeTextInput).controlTextDidChange(
                Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        controller.showWindow(nil)
        try await wait { controller.window?.alphaValue == 1 }
        jump(65)
        controller.handle(hit("hierarchy.files"))
        controller.surface.keyDown(with: key(124))
        controller.surface.keyDown(with: key(124))
        precondition(hit("hierarchy.files.row.app").accessibility.checked == true)
        controller.surface.keyDown(with: key(36))
        precondition(frame().hits.contains { $0.value == "Opened App.swift." })
        controller.surface.keyDown(with: key(120))
        try await wait { field("Rename file").currentEditor() != nil }
        let rename = field("Rename file"), delegate = rename.delegate as! NativeTextInput,
            editor = rename.currentEditor() as! NSTextView
        precondition(editor.selectedRange() == NSRange(location: 0, length: 3))
        editor.setMarkedText(
            "改", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(
            !delegate.control(
                rename, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        editor.unmarkText()
        _ = delegate.control(
            rename, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        precondition(
            hit("hierarchy.files.row.app").accessibility.label?.hasPrefix("App.swift,") == true)
        controller.surface.keyDown(with: key(120))
        try await wait { rename.currentEditor() != nil }
        change(rename, "  Résumé.swift  ")
        _ = delegate.control(
            rename, textView: rename.currentEditor() as! NSTextView,
            doCommandBy: #selector(NSResponder.insertNewline(_:)))
        precondition(
            hit("hierarchy.files.row.app").accessibility.label?.hasPrefix("Résumé.swift,") == true)
        let search = field("Search files")
        change(search, "Icon")
        try await wait { frame().hits.contains { $0.value == "hierarchy.files.row.logo" } }
        precondition(!frame().hits.contains { $0.value == "hierarchy.files.row.app" })
        controller.handle(hit("hierarchy.files.clear"))
        precondition(frame().hits.contains { $0.value == "hierarchy.files.row.app" })
        controller.handle(hit("hierarchy.files.row.app"))
        controller.surface.keyDown(with: key(120))
        try await wait { rename.currentEditor() != nil }
        change(rename, "Scrolled.swift")
        controller.scroll(-10_000)
        _ = frame()
        precondition(rename.isHidden)
        jump(65)
        precondition(
            hit("hierarchy.files.row.app").accessibility.label?.hasPrefix("Scrolled.swift,") == true)
        jump(66)
        let filter = field("Filter JSON keys")
        change(filter, "failed")
        try await wait {
            frame().hits.contains { $0.value == "hierarchy.json.row.steps[0].failed" }
        }
        controller.handle(hit("hierarchy.json.row.steps[0].failed"))
        precondition(copied() == "steps[0].failed")
        controller.surface.keyDown(with: key(8, .command))
        precondition(copied() == "steps[0].failed")
        let outline = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityRole() == .outline && $0.accessibilityLabel() == "JSON tree" }
        precondition(outline != nil)
        let rows = (outline!.accessibilityRows() ?? []).compactMap { $0 as? NSAccessibilityElement }
        precondition(
            rows.contains {
                $0.accessibilityRole() == .row && $0.accessibilityDisclosureLevel() == 3
                    && $0.isAccessibilitySelected()
            })
        controller.handle(hit("hierarchy.json.clear"))
        let body = hit("hierarchy.json").rect
        for _ in 0..<200
        where !frame().hits.contains(where: { $0.value == "hierarchy.json.row.[\"a.b\"][\"x y\"]" })
        {
            _ = controller.surface.acceptsScrollAt?(CGPoint(x: body.x + 100, y: body.y + 100))
            controller.surface.pixelScrollAction?(8)
        }
        try await wait {
            frame().hits.contains { $0.value == "hierarchy.json.row.[\"a.b\"][\"x y\"]" }
        }
        controller.handle(hit("hierarchy.json.row.[\"a.b\"][\"x y\"]"))
        precondition(copied() == "[\"a.b\"][\"x y\"]")
        controller.handle(hit("hierarchy.json.all"))
        try await wait {
            frame().hits.filter { $0.value.hasPrefix("hierarchy.json.row.") }.count == 1
        }
        controller.handle(hit("hierarchy.json.all"))
        try await wait {
            frame().hits.filter { $0.value.hasPrefix("hierarchy.json.row.") }.count > 1
        }
        controller.surface.keyDown(with: key(53))
        precondition(controller.window?.isVisible == true)
        print(
            "Native hierarchy checks passed: keyboard navigation, UTF-16 rename selection, IME/cancel/commit, search, offscreen commit, ordered path copy, outline AX and animated collapse/expand."
        )
    }
}
