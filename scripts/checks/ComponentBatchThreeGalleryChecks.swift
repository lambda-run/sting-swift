import AppKit
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Real native events for the third source-parity batch. All request actions
/// use the gallery's local simulator; citation previews expose metadata only.
@MainActor enum ComponentBatchThreeGalleryChecks {
    static func run(_ controller: UILibraryWindow, copied: () -> [String]) async throws {
        controller.showWindow(nil)
        try await wait {
            controller.window?.isVisible == true && controller.window?.alphaValue == 1
        }
        try await diff(controller, copied: copied)
        try await permission(controller)
        try await citations(controller)
        print("Native batch-three checks passed: Diff, permission request and inline citations.")
    }

    private static func hit(_ id: String, _ controller: UILibraryWindow, line: Int = #line)
        -> HitRegion
    {
        guard
            let region = GalleryCheckSupport.frame(controller).hits.first(where: {
                $0.value == id || $0.keyboardID == id
            })
        else {
            preconditionFailure("Missing batch-three component target \(id) at line \(line)")
        }
        return region
    }
    private static func jump(_ index: Int, _ controller: UILibraryWindow) {
        controller.scroll(-100_000)
        controller.scroll(
            UILibrary.navigationScrollTarget(
                index, width: controller.surface.bounds.width,
                height: controller.surface.bounds.height))
        _ = GalleryCheckSupport.frame(controller)
    }
    private static func key(_ code: UInt16, _ controller: UILibraryWindow) -> NSEvent {
        NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber,
            characters: code == 48 ? "\t" : "")
    }
    private static func mouse(
        _ type: NSEvent.EventType, _ rect: Rect, _ controller: UILibraryWindow
    ) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: controller.surface.convert(
                NSPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: controller.window!.windowNumber,
            context: nil,
            eventNumber: 0, clickCount: 1, pressure: type == .mouseMoved ? 0 : 1)!
    }
    private static func wait(seconds: Double = 3, line: Int = #line, _ condition: () -> Bool)
        async throws
    {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure("Batch-three component interaction timed out at line \(line)")
    }
    private static func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
    private static func drawnText(_ controller: UILibraryWindow) -> String {
        GalleryCheckSupport.frame(controller).commands.compactMap { command -> String? in
            switch command {
            case .text(_, let text, _, _, _), .rightText(_, let text, _, _, _),
                .centerText(_, let text, _, _, _):
                return text
            case .styledText(_, let runs, _, _): return runs.map(\.text).joined()
            default: return nil
            }
        }.joined(separator: "\n")
    }

    static func diff(_ controller: UILibraryWindow, copied: () -> [String]) async throws {
        let surface = controller.surface
        func frame() -> DisplayList {
            surface.draw()
            var list = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
            controller.render(&list, width: surface.bounds.width, height: surface.bounds.height)
            return list
        }
        func hit(_ id: String) -> HitRegion {
            guard let hit = frame().hits.first(where: { $0.value == id }) else {
                preconditionFailure("Missing diff target \(id)")
            }
            return hit
        }
        func jump() {
            controller.scroll(-100_000)
            controller.scroll(
                UILibrary.navigationScrollTarget(
                    102, width: surface.bounds.width, height: surface.bounds.height))
            _ = frame()
        }
        func key(_ code: UInt16) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber)
        }
        controller.window?.setContentSize(NSSize(width: 1280, height: 840))
        jump()
        precondition(hit("code.diff.mode.unified").accessibility.checked == true)
        controller.handle(hit("code.diff.mode.split"))
        precondition(hit("code.diff.mode.split").accessibility.checked == true)
        surface.keyDown(with: key(115))
        precondition(hit("code.diff.mode.unified").accessibility.checked == true)
        surface.keyDown(with: key(119))
        precondition(hit("code.diff.mode.split").accessibility.checked == true)
        controller.handle(hit("code.diff.copy"))
        precondition(
            copied().last == UILibrary.diffAfter, "Diff copy must preserve the exact new file")
        precondition(hit("code.diff.copy").accessibility.label == "Copied new version")
        try await Task.sleep(for: .milliseconds(1600))
        precondition(hit("code.diff.copy").accessibility.label == "Copy new version")
        controller.window?.setContentSize(NSSize(width: 420, height: 780))
        jump()
        precondition(
            !frame().hits.contains { $0.value.hasPrefix("code.diff.mode.") },
            "Narrow diffs force unified view")
        let pane = hit("code.diff.pane.unified")
        precondition(
            pane.accessibility.help?.contains("horizontally") == true,
            "The narrow fixture must exercise overflow")
        controller.handle(pane)
        func codeX() -> Double {
            frame().commands.compactMap { command -> Double? in
                if case .styledText(let rect, let runs, _, _) = command,
                    runs.map(\.text).joined().contains("@@ -1,7 +1,8 @@ createFlow")
                {
                    return rect.x
                }
                return nil
            }.first!
        }
        let initialX = codeX()
        surface.keyDown(with: key(124))
        precondition(abs(codeX() - (initialX - 40)) < 0.01)
        surface.keyDown(with: key(115))
        precondition(abs(codeX() - initialX) < 0.01)
        let originalY = hit("code.diff.pane.unified").rect.y
        surface.pixelScrollAction?(40)
        precondition(
            abs(hit("code.diff.pane.unified").rect.y - (originalY - 40)) < 0.01,
            "Vertical scrolling over the diff must move the page")
        controller.window?.setContentSize(NSSize(width: 1280, height: 840))
        jump()
        precondition(
            hit("code.diff.mode.split").accessibility.checked == true,
            "Responsive unified mode must retain the chosen split mode")
        print(
            "Native Diff checks passed: mode keys and responsive retention, exact new-version copy, feedback expiry, horizontal overflow and page wheel."
        )
    }
    static func permission(_ controller: UILibraryWindow) async throws {
        let surface = controller.surface
        controller.window?.setContentSize(NSSize(width: 1280, height: 840))
        jump(100, controller)
        func target(_ suffix: String, line: Int = #line) -> HitRegion {
            hit("permission.request." + suffix, controller, line: line)
        }
        func status() -> String { target("status").accessibility.label ?? "" }
        func has(_ suffix: String) -> Bool {
            GalleryCheckSupport.frame(controller).hits.contains { $0.value == "permission.request." + suffix }
        }
        controller.handle(target("reset"))
        precondition(status().contains("Send an email"))

        // Native AppKit editors, including Unicode and multiline text, must feed
        // the same captured draft that the simulated request eventually reports.
        controller.handle(target("edit"))
        try await wait {
            descendants(surface).contains {
                $0.accessibilityIdentifier() == "permission.request.subject" && !$0.isHidden
            }
        }
        let subject = descendants(surface).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityIdentifier() == "permission.request.subject" }!
        let message = descendants(surface).compactMap { $0 as? NSTextView }
            .first { $0.accessibilityIdentifier() == "permission.request.message" }!
        precondition(
            subject.accessibilityLabel() == "Subject" && message.accessibilityLabel() == "Message")
        try await wait {
            !subject.isHiddenOrHasHiddenAncestor && !message.isHiddenOrHasHiddenAncestor
                && has("back") && has("send")
        }
        precondition(controller.window!.makeFirstResponder(subject))
        try await wait { subject.currentEditor() != nil }
        let subjectEditor = subject.currentEditor() as! NSTextView
        subjectEditor.insertText(
            "   ", replacementRange: NSRange(location: 0, length: subjectEditor.string.utf16.count))
        precondition(controller.window!.makeFirstResponder(surface))
        _ = GalleryCheckSupport.frame(controller)
        precondition(!has("send"), "A native whitespace-only subject must disable Send now")
        precondition(controller.window!.makeFirstResponder(subject))
        let acceptedSubject = "  Launch café 👩🏽‍💻 update  "
        let acceptedEditor = subject.currentEditor() as! NSTextView
        acceptedEditor.insertText(
            acceptedSubject,
            replacementRange: NSRange(location: 0, length: acceptedEditor.string.utf16.count))
        precondition(controller.window!.makeFirstResponder(message))
        let acceptedMessage = "First line café\nSecond line 👩🏽‍💻"
        message.insertText(
            acceptedMessage,
            replacementRange: NSRange(location: 0, length: message.string.utf16.count))
        precondition(controller.window!.makeFirstResponder(surface))
        _ = GalleryCheckSupport.frame(controller)
        precondition(subject.stringValue == acceptedSubject && message.string == acceptedMessage)
        controller.handle(target("back"))
        controller.handle(target("preview"))
        precondition(
            drawnText(controller).contains(acceptedSubject),
            "Preview must preserve the native subject verbatim")
        precondition(
            drawnText(controller).contains("Second line 👩🏽‍💻"),
            "Preview must include the native multiline message")
        try await wait { has("always") && has("allow") }
        controller.handle(target("always"))
        precondition(target("always").accessibility.checked == true)
        controller.handle(target("allow"))
        precondition(status().contains("Sending"))
        precondition(
            !has("allow") && !has("send"),
            "The pending request must not expose duplicate approval controls")
        try await wait(seconds: 1) { status().contains("delivered") }
        try await wait(seconds: 3) { status().contains("Sent to 12 people") }
        precondition(
            status().contains(acceptedSubject),
            "The completed request must report the captured native draft")
        try await wait { has("undo") }
        controller.handle(target("undo"))
        precondition(status().contains("Undoing"))
        try await Task.sleep(for: .milliseconds(100))
        precondition(
            status().contains("Undoing"),
            "The simulated undo must remain pending for its asynchronous callback")
        try await wait(seconds: 1.5) { status().contains("Send undone") }
        precondition(!has("undo"), "Completed undo must not be available twice")

        try await wait { has("reset") }
        controller.handle(target("reset"))
        try await wait { has("deny") }
        controller.handle(target("deny"))
        try await wait(seconds: 1) { status().contains("Declined") }
        precondition(!has("undo") && !has("allow"))
        controller.handle(target("reset"))
        try await wait { has("allow") }
        controller.handle(target("allow"))
        try await wait(seconds: 1) { status().contains("delivered") }
        controller.handle(target("reset"))
        precondition(status().contains("Send an email"))
        try await Task.sleep(for: .milliseconds(2200))
        precondition(
            status().contains("Send an email") && has("allow") && !has("undo"),
            "Reset must cancel pending simulated work and reject late completion callbacks")
        print(
            "Native permission checks passed: real Unicode subject/message editors, preview, always, progress, captured draft, undo, deny and reset cancellation."
        )
    }

    static func citations(_ controller: UILibraryWindow) async throws {
        let surface = controller.surface
        controller.window?.setContentSize(NSSize(width: 1280, height: 840))
        jump(101, controller)
        // Leave enough room above the first inline anchor for its preview to
        // extend above the specimen card, proving it uses the global overlay.
        controller.scroll(-140)
        _ = GalleryCheckSupport.frame(controller)
        func target(_ id: String) -> HitRegion { hit(id, controller) }
        func preview(_ index: Int) -> HitRegion? {
            GalleryCheckSupport.frame(controller).hits.first { $0.value == "citation.\(index).preview" }
        }
        let originalPointer = CGEvent(source: nil)?.location
        defer { if let originalPointer { CGWarpMouseCursorPosition(originalPointer) } }
        func positionPointer(_ point: NSPoint) {
            let screen = controller.window!.convertPoint(toScreen: surface.convert(point, to: nil))
            let top = NSScreen.screens.first!.frame.maxY
            precondition(
                CGWarpMouseCursorPosition(CGPoint(x: screen.x, y: top - screen.y)) == .success)
        }
        func hover(_ id: String) {
            let rect = target(id).rect
            positionPointer(NSPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2))
            surface.mouseMoved(with: mouse(.mouseMoved, rect, controller))
            _ = GalleryCheckSupport.frame(controller)
        }
        func leave() {
            positionPointer(NSPoint(x: -20, y: -20))
            surface.mouseExited(with: mouse(.mouseMoved, Rect(0, 0, 1, 1), controller))
            _ = GalleryCheckSupport.frame(controller)
        }
        let paragraph = target("citation.paragraph")
        let specimenTop = paragraph.rect.y - 76
        for index in 0..<3 {
            let anchor = target("citation.\(index)")
            precondition(
                paragraph.rect.contains(anchor.rect),
                "Citation markers must occupy their authored inline paragraph positions")
            precondition(
                target("citation.source.\(index)").rect.y >= paragraph.rect.y
                    + paragraph.rect.height,
                "The source list must remain separate from inline anchors")
        }
        let preceding = GalleryCheckSupport.frame(controller).commands.compactMap { command -> Rect? in
            if case .text(let rect, let text, _, _, _) = command,
                text == "Most users finish onboarding in under 3 minutes"
            {
                return rect
            }
            return nil
        }.first!
        let anchor = target("citation.0").rect
        precondition(
            abs(anchor.x - (preceding.x + preceding.width + 1)) < 2
                && abs(anchor.y - preceding.y - 2) < 1,
            "Source 1 must follow the actual measured text glyphs rather than a separate marker row"
        )
        FileHandle.standardError.write(
            Data(("Citation before hover: " + controller.citationDiagnostics + "\n").utf8))
        hover("citation.0")
        FileHandle.standardError.write(
            Data(("Citation after hover: " + controller.citationDiagnostics + "\n").utf8))
        try await Task.sleep(for: .milliseconds(100))
        precondition(preview(0) == nil, "Citation hover must respect the 300ms opening delay")
        try await Task.sleep(for: .milliseconds(350))
        FileHandle.standardError.write(
            Data(("Citation after deadline: " + controller.citationDiagnostics + "\n").utf8))
        try await wait(seconds: 1) { preview(0) != nil }
        try await wait(seconds: 1) { (preview(0)?.rect.width ?? 0) > 249 }
        let popup = preview(0)!
        precondition(
            popup.accessibility.role == .staticText
                && popup.accessibility.label?.contains("Product analytics") == true)
        precondition(popup.accessibility.label?.contains("Last 30 days, 4,210 sessions.") == true)
        precondition(
            popup.rect.y < specimenTop,
            "The citation preview must be able to extend beyond the specimen card clip")
        surface.draw()
        let native = (surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        precondition(
            native.contains {
                $0.accessibilityRole() == .staticText
                    && $0.accessibilityLabel()?.contains("Product analytics") == true
            })
        leave()
        try await Task.sleep(for: .milliseconds(60))
        precondition(
            preview(0) != nil, "The 150ms closing delay must allow crossing the anchor/preview gap")
        hover("citation.0.preview")
        try await Task.sleep(for: .milliseconds(180))
        precondition(preview(0) != nil, "Entering the preview must cancel a pending close")
        leave()
        try await wait(seconds: 1) { preview(0) == nil }

        controller.handle(target("citation.1"))
        try await wait(seconds: 1) { preview(1) != nil }
        leave()
        surface.keyDown(with: key(48, controller))
        try await Task.sleep(for: .milliseconds(200))
        precondition(
            preview(1) != nil,
            "Clicking a citation must pin its metadata preview after both hover and keyboard focus leave"
        )
        surface.keyDown(with: key(53, controller))
        try await wait(seconds: 1) { preview(1) == nil }
        try await Task.sleep(for: .milliseconds(350))
        precondition(
            preview(1) == nil && controller.window?.isVisible == true,
            "Escape must dismiss and suppress reopening while keeping the catalog open")
        controller.handle(target("citation.2"))
        try await wait(seconds: 1) { preview(2) != nil }
        let card = target("citation.paragraph").rect
        let blank = Rect(card.x - 12, card.y - 30, 2, 2)
        surface.mouseDown(with: mouse(.leftMouseDown, blank, controller))
        surface.mouseUp(with: mouse(.leftMouseUp, blank, controller))
        try await wait(seconds: 1) { preview(2) == nil }

        controller.window?.setContentSize(NSSize(width: 420, height: 560))
        jump(101, controller)
        let bottomAnchor = target("citation.0").rect
        controller.scroll(bottomAnchor.y - (surface.bounds.height - 32))
        _ = GalleryCheckSupport.frame(controller)
        controller.handle(target("citation.0"))
        try await wait(seconds: 1) { (preview(0)?.rect.width ?? 0) > 249 }
        let clamped = preview(0)!.rect
        precondition(
            Rect(0, 0, surface.bounds.width, surface.bounds.height).contains(clamped),
            "A narrow, near-edge citation preview must clamp into the global window viewport")
        surface.keyDown(with: key(53, controller))
        print(
            "Native citation checks passed: genuine inline glyph anchors, delayed hover, preview gap, global overlay/AX metadata, pin, Escape, outside dismissal and narrow edge clamping."
        )
    }

}
