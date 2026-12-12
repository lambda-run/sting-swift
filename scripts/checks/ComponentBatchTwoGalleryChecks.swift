import AppKit
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Native interaction coverage for Agent plan, Inline edit and Before / after.
@MainActor enum ComponentBatchTwoGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        let surface = controller.surface
        func frame() -> DisplayList {
            surface.draw()
            var list = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
            controller.render(&list, width: surface.bounds.width, height: surface.bounds.height)
            return list
        }
        func hit(_ id: String, line: Int = #line) -> HitRegion {
            guard let region = frame().hits.first(where: { $0.value == id || $0.keyboardID == id })
            else {
                preconditionFailure("Missing batch-two component target \(id) at line \(line)")
            }
            return region
        }
        func jump(_ index: Int) {
            controller.scroll(-100_000)
            controller.scroll(
                UILibrary.navigationScrollTarget(
                    index, width: surface.bounds.width, height: surface.bounds.height))
            _ = frame()
        }
        func key(_ code: UInt16) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber,
                characters: code == 48 ? "\t" : "")
        }
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: surface.convert(point, to: nil), modifierFlags: [],
                timestamp: 0,
                windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1)!
        }
        func wait(seconds: Double = 4, line: Int = #line, _ condition: () -> Bool) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + seconds
            while ProcessInfo.processInfo.systemUptime < deadline {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            preconditionFailure(
                "Batch-two interaction timed out at line \(line): plan=\(controller.agentPlanPlayback.current), visible=\(controller.agentPlanPlayback.isVisible), deadline=\(String(describing:controller.agentPlanPlayback.nextDeadline)); \(controller.citationDiagnostics)"
            )
        }
        func titleField() -> NSTextField? {
            surface.subviews.compactMap { $0 as? NSTextField }.first {
                $0.accessibilityLabel() == "title"
            }
        }
        func title() -> String { hit("inline.edit").accessibility.label ?? "" }
        func comparison() -> Double { hit("slider:media.compare").slider!.value }
        func planStatus() -> String { hit("agent.plan.status").accessibility.label ?? "" }
        controller.showWindow(nil)
        try await wait {
            controller.window?.isVisible == true && controller.window?.alphaValue == 1
        }

        // Exercise the real field editor rather than assigning the model's draft.
        jump(98)
        precondition(title() == "Q4 planning notes, edit title")
        controller.handle(hit("inline.edit"))
        try await wait { titleField()?.currentEditor() != nil }
        let field = titleField()!
        func editor() -> NSTextView { field.currentEditor() as! NSTextView }
        func replace(_ text: String) {
            let view = editor()
            view.insertText(
                text, replacementRange: NSRange(location: 0, length: view.string.utf16.count))
        }
        func command(_ selector: Selector) -> Bool {
            field.delegate?.control?(field, textView: editor(), doCommandBy: selector) ?? false
        }
        precondition(
            editor().selectedRange()
                == NSRange(location: 0, length: "Q4 planning notes".utf16.count),
            "Opening inline edit must select the existing title")
        precondition(field.accessibilityIdentifier() == "inline.input")
        precondition(
            (surface.accessibilityChildren() ?? []).contains { ($0 as AnyObject) === field },
            "The real editor must own the inline input accessibility element")
        replace("  Résumé 👩🏽‍💻 planning  ")
        precondition(command(#selector(NSResponder.insertNewline(_:))))
        try await wait { frame().hits.contains { $0.value == "inline.edit" } }
        precondition(
            title() == "Résumé 👩🏽‍💻 planning, edit title", "Enter must save the trimmed native value")
        precondition(hit("inline.helper").accessibility.label == "Saved just now")

        controller.handle(hit("inline.edit"))
        try await wait { field.currentEditor() != nil }
        replace("Discard this draft")
        precondition(command(#selector(NSResponder.cancelOperation(_:))))
        try await wait { frame().hits.contains { $0.value == "inline.edit" } }
        precondition(
            title() == "Résumé 👩🏽‍💻 planning, edit title", "Escape must preserve the accepted title")
        precondition(
            controller.window?.isVisible == true,
            "Escape must cancel editing without closing the window")

        controller.handle(hit("inline.edit"))
        try await wait { field.currentEditor() != nil }
        replace("  Saved on blur  ")
        precondition(controller.window!.makeFirstResponder(surface))
        try await wait { frame().hits.contains { $0.value == "inline.edit" } }
        precondition(
            title() == "Saved on blur, edit title", "Leaving the native editor must save once")

        controller.handle(hit("inline.edit"))
        try await wait { field.currentEditor() != nil }
        let composing = editor(), marked = String(repeating: "界", count: 90)
        composing.setMarkedText(
            marked, selectedRange: NSRange(location: marked.utf16.count, length: 0),
            replacementRange: NSRange(location: 0, length: composing.string.utf16.count))
        precondition(
            composing.hasMarkedText() && composing.string == marked,
            "The 80-unit limit must not truncate an active input-method composition")
        precondition(
            !command(#selector(NSResponder.insertNewline(_:))),
            "Enter must remain available to the input method")
        precondition(
            field.currentEditor() != nil && !frame().hits.contains { $0.value == "inline.edit" })
        let emoji = String(repeating: "😀", count: 45)
        composing.insertText(
            emoji, replacementRange: NSRange(location: 0, length: composing.string.utf16.count))
        precondition(!composing.hasMarkedText())
        _ = frame()
        precondition(command(#selector(NSResponder.insertNewline(_:))))
        try await wait { frame().hits.contains { $0.value == "inline.edit" } }
        precondition(
            title() == String(repeating: "😀", count: 40) + ", edit title",
            "Settled input must respect the 80 UTF-16-unit limit without splitting an emoji")

        controller.handle(hit("inline.edit"))
        try await wait { field.currentEditor() != nil }
        replace("Saved with Tab")
        precondition(command(#selector(NSResponder.insertTab(_:))))
        try await wait {
            field.currentEditor() == nil && frame().hits.contains { $0.value == "inline.edit" }
        }
        precondition(
            title() == "Saved with Tab, edit title", "Tab must save and leave the native field")
        controller.handle(hit("inline.edit"))
        try await wait { field.currentEditor() != nil }
        controller.handle(hit("reset"))
        _ = frame()
        precondition(
            field.isHidden && field.currentEditor() == nil,
            "Global reset must release the hidden inline editor")
        precondition(title() == "Q4 planning notes, edit title")

        controller.handle(hit("inline.edit"))
        try await wait { field.currentEditor() != nil }
        let scrollingEditor = editor(), scrollMarked = String(repeating: "界", count: 90)
        scrollingEditor.setMarkedText(
            scrollMarked, selectedRange: NSRange(location: 90, length: 0),
            replacementRange: NSRange(location: 0, length: scrollingEditor.string.utf16.count))
        precondition(scrollingEditor.hasMarkedText())
        jump(0)
        precondition(
            field.isHidden && field.currentEditor() == nil && !scrollingEditor.hasMarkedText(),
            "Scrolling away must settle native composition before hiding the editor")
        jump(98)
        precondition(
            title() == String(repeating: "界", count: 80) + ", edit title",
            "Offscreen blur must save the settled composition with the UTF-16 limit")

        // First reveal only 36 pixels of the picture, below the intro threshold.
        // An explicit press must still capture across the subsequent render.
        let absolutePicture = UILibrary.imageCompareBody(width: surface.bounds.width).fitting(
            aspectRatio: 4.0 / 3)
        let partialScroll = absolutePicture.y - surface.bounds.height + 36
        precondition(36 < absolutePicture.height * 0.5)
        controller.scroll(-100_000)
        controller.scroll(partialScroll)
        _ = frame()
        let partialY = surface.bounds.height - 18
        let partialStart = CGPoint(x: absolutePicture.x + absolutePicture.width * 0.25, y: partialY)
        let partialEnd = CGPoint(x: absolutePicture.x + absolutePicture.width * 0.8, y: partialY)
        surface.mouseDown(with: mouse(.leftMouseDown, partialStart))
        _ = frame()
        surface.mouseDragged(with: mouse(.leftMouseDragged, partialEnd))
        surface.mouseUp(with: mouse(.leftMouseUp, partialEnd))
        jump(99)
        precondition(
            abs(comparison() - 80) < 0.01,
            "An explicit drag must survive rendering below the intro visibility threshold")
        // A value-bearing AX action must target the current slider after redraw.
        var slider = hit("slider:media.compare")
        slider.value = "50"
        controller.handle(slider)
        precondition(comparison() == 50)
        let focusRect = hit("media.compare.before").rect
        let focusPoint = CGPoint(
            x: focusRect.x + focusRect.width / 2, y: focusRect.y + focusRect.height / 2)
        surface.mouseDown(with: mouse(.leftMouseDown, focusPoint))
        surface.mouseUp(with: mouse(.leftMouseUp, focusPoint))
        precondition(comparison() == 50)
        surface.draw()
        let ax = (surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        .first {
            $0.accessibilityRole() == .slider && $0.accessibilityLabel() == "Comparison position"
        }!
        precondition(ax.accessibilityPerformIncrement())
        try await wait { comparison() == 55 }
        precondition(ax.accessibilityPerformDecrement())
        try await wait { comparison() == 50 }
        surface.keyDown(with: key(124))
        precondition(comparison() == 55)
        surface.keyDown(with: key(123))
        precondition(comparison() == 50)
        surface.keyDown(with: key(115))
        precondition(comparison() == 0)
        surface.keyDown(with: key(119))
        precondition(comparison() == 100)
        let picture = hit("media.compare.before").rect
        let start = CGPoint(
            x: picture.x + picture.width * 0.25, y: picture.y + picture.height * 0.2)
        let end = CGPoint(x: picture.x + picture.width * 0.8, y: picture.y + picture.height * 0.8)
        surface.mouseDown(with: mouse(.leftMouseDown, start))
        precondition(
            abs(comparison() - 25) < 0.01,
            "Mouse presses anywhere on the picture must position the divider")
        surface.mouseDragged(with: mouse(.leftMouseDragged, end))
        surface.mouseUp(with: mouse(.leftMouseUp, end))
        precondition(
            abs(comparison() - 80) < 0.01, "Captured dragging must use the whole image width")
        let position = comparison(), beforeY = hit("media.compare.before").rect.y
        _ = surface.acceptsScrollAt?(
            CGPoint(x: picture.x + picture.width / 2, y: picture.y + picture.height / 2))
        surface.pixelScrollAction?(40)
        precondition(
            abs(hit("media.compare.before").rect.y - (beforeY - 40)) < 0.01,
            "Vertical wheel input over the comparison must scroll the page")
        precondition(comparison() == position, "Page scrolling must preserve the comparison value")

        controller.window?.orderFrontRegardless()
        try await wait { controller.window?.occlusionState.contains(.visible) == true }
        jump(97)
        controller.handle(hit("agent.plan.replay"))
        precondition(planStatus().hasPrefix("Step 1 of 4:"))
        try await Task.sleep(for: .milliseconds(80))
        jump(0)
        try await Task.sleep(for: .milliseconds(2100))
        jump(97)
        precondition(
            planStatus().hasPrefix("Step 1 of 4:"), "Hidden time must not advance the agent plan")
        FileHandle.standardError.write(
            Data(
                ("Agent plan before wait: current=\(controller.agentPlanPlayback.current), visible=\(controller.agentPlanPlayback.isVisible), deadline=\(String(describing:controller.agentPlanPlayback.nextDeadline)); \(controller.citationDiagnostics)\n")
                    .utf8))
        try await wait { planStatus().hasPrefix("Step 2 of 4:") }
        try await wait(seconds: 8) { planStatus() == "Done · summary ready" }
        try await Task.sleep(for: .milliseconds(200))
        precondition(planStatus() == "Done · summary ready", "Completed plans must remain settled")
        controller.handle(hit("agent.plan.replay"))
        precondition(planStatus().hasPrefix("Step 1 of 4:"), "Replay must restart a completed plan")
        controller.close()
        print(
            "Native batch-two checks passed: inline native selection/trimmed save/Escape/blur/IME limit/Tab, comparison AX/keyboard/full-image drag/page wheel, agent replay/offscreen pause/completion."
        )
    }
}
