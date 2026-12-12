import AppKit
import StingRender
import OneShotUICatalogSupport

@MainActor enum ListGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            GalleryCheckSupport.frame(controller, width: 920, height: 780)
        }
        func hit(_ id: String, line: Int = #line) -> HitRegion {
            guard let found = frame().hits.first(where: { $0.value == id }) else {
                preconditionFailure("Missing list hit \(id) at \(line)")
            }
            return found
        }
        func wait(_ condition: () -> Bool, line: Int = #line) async throws {
            for _ in 0..<180 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("Native list condition timed out at \(line)")
        }
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber,
                characters: code == 48 ? "\t" : "", modifiers: flags)
        }
        controller.showWindow(nil)
        try await wait {
            controller.window?.isVisible == true && controller.window?.alphaValue == 1
        }
        controller.scroll(100_000)
        _ = frame()
        controller.handle(hit("tasks.input"))
        let field = controller.surface.subviews.compactMap { $0 as? NSTextField }.first {
            $0.accessibilityLabel() == "New task"
        }!
        let editor = field.currentEditor() as! NSTextView
        func submit(_ text: String) {
            field.stringValue = text
            field.delegate?.controlTextDidChange?(
                Notification(name: NSControl.textDidChangeNotification, object: field))
            precondition(
                field.delegate?.control?(
                    field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
                    == true)
        }
        submit("  ")
        precondition(field.currentEditor() != nil)
        editor.setMarkedText(
            "候補", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(
            field.delegate?.control?(
                field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
                != true)
        editor.unmarkText()
        submit("Café 👩🏽‍💻")
        try await wait { frame().hits.contains { $0.accessibility.label == "Café 👩🏽‍💻" } }
        let task = frame().hits.first { $0.accessibility.label == "Café 👩🏽‍💻" }!
        controller.handle(task)
        precondition(frame().hits.first { $0.value == task.value }?.accessibility.checked == true)
        let remove = frame().hits.first { $0.accessibility.label == "Remove Café 👩🏽‍💻" }!
        controller.handle(remove)
        controller.handle(remove)
        precondition(!frame().hits.contains { $0.value == task.value })
        controller.handle(hit("sort.research"))
        controller.surface.keyDown(with: key(125, [.option]))
        precondition(hit("sort.research").accessibility.label?.contains("position 2 of 4") == true)
        try await Task.sleep(for: .milliseconds(600))
        _ = frame()
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: controller.surface.convert(point, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let start = hit("sort.research").rect, point = CGPoint(x: start.x + 16, y: start.y + 16),
            end = CGPoint(x: point.x, y: start.y + 100)
        controller.surface.mouseDown(with: mouse(.leftMouseDown, point))
        controller.surface.mouseDragged(with: mouse(.leftMouseDragged, end))
        controller.surface.mouseUp(with: mouse(.leftMouseUp, end))
        try await wait {
            frame().hits.contains {
                $0.value == "sort.research"
                    && $0.accessibility.label?.contains("position 4 of 4") == true
            }
        }
        let again = hit("sort.research").rect, grab = CGPoint(x: again.x + 16, y: again.y + 16)
        controller.surface.mouseDown(with: mouse(.leftMouseDown, grab))
        controller.surface.mouseDragged(
            with: mouse(.leftMouseDragged, CGPoint(x: grab.x, y: grab.y - 200)))
        controller.surface.keyDown(with: key(53))
        try await wait {
            frame().hits.contains {
                $0.value == "sort.research"
                    && $0.accessibility.label?.contains("position 4 of 4") == true
            }
        }
        precondition(controller.window?.isVisible == true)
        controller.handle(hit("tasks.input"))
        controller.scroll(-100_000)
        precondition(field.isHidden && controller.window?.firstResponder !== editor)
        controller.close()
        print(
            "Native list checks passed: blank input, Unicode/IME submit, completion, stale removal, keyboard reorder, captured drag/drop, Escape cancellation, stable identity and focused-field scroll hiding."
        )
    }
}
