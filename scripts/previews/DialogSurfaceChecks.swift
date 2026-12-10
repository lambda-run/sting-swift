import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingRender

@MainActor enum DialogSurfaceChecks {
    private static func text(_ list: DisplayList) -> String {
        list.commands.compactMap { command -> String? in
            switch command {
            case .text(_, let text, _, _, _), .centerText(_, let text, _, _, _),
                .rightText(_, let text, _, _, _):
                text
            case .styledText(_, let runs, _, _): runs.map(\.text).joined()
            default: nil
            }
        }.joined(separator: "\n")
    }
    private static func key(
        _ code: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = [],
        in controller: SurfaceWindowController
    ) {
        controller.surface.keyDown(
            with: NativeCheckSupport.key(code, windowNumber: controller.window!.windowNumber,
            characters: characters, ignoringModifiers: characters, modifiers: modifiers))
    }
    private static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Dialog fixture did not reach the expected state")
    }
    static func run(store: WorkspaceStore? = nil, output: URL, device: MTLDevice) async throws {
        var values: [String] = [], events: [String] = []
        let prompt = try TextPromptWindow(title: "Rename item", initial: "Planning notes") {
            values.append($0)
            events.append("submit")
        }
        defer { prompt.close() }
        prompt.didClose = { events.append("close") }
        _ = PreviewSurfaces.frame(prompt)
        let field = prompt.surface.subviews.compactMap { $0 as? NSTextField }.first!
        prompt.window?.makeFirstResponder(field)
        precondition(field.currentEditor() != nil)
        for theme in [ColorTheme.light, .sting] {
            try PreviewSurfaces.export(
                prompt, name: "dialog-rename-\(theme.rawValue)", theme: theme, device: device,
                output: output)
        }
        field.stringValue = "  "
        prompt.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
        precondition(
            prompt.control(
                field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))
            ))
        precondition(values.isEmpty && !PreviewSurfaces.frame(prompt).hits.contains { $0.action == .apply })
        precondition(text(PreviewSurfaces.frame(prompt)).contains("Enter some text"))
        try PreviewSurfaces.export(
            prompt, name: "dialog-rename-invalid-light", theme: .light, device: device,
            output: output)
        field.stringValue = "  Résumé 🙂  "
        prompt.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
        _ = prompt.control(
            field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        _ = prompt.control(
            field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        precondition(
            values == ["  Résumé 🙂  "] && events == ["close", "submit"],
            "A valid prompt must preserve input and submit exactly once")
        var cleared: String?
        let search = try TextPromptWindow(
            title: "Find resource", initial: "old search", fieldLabel: "Search", allowsEmpty: true
        ) { cleared = $0 }
        defer { search.close() }
        let searchField = search.surface.subviews.compactMap { $0 as? NSTextField }.first!
        searchField.stringValue = ""
        _ = search.control(
            searchField, textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertNewline(_:)))
        precondition(cleared == "", "Clearing resource search must remain supported")

        var chosen: [Int] = [], closed = 0
        weak var reentrant: NoticeWindow?
        let notice = try NoticeWindow(
            title: "Remove item?", message: "Remove this local example? You can undo it afterward.",
            choices: ["Cancel", "Remove example"], destructiveIndex: 1,
            confirmationKeys: ConfirmationKeys(affirmative: 1, negative: 0)
        ) { index in
            chosen.append(index)
            reentrant?.close()
        }
        reentrant = notice
        notice.didClose = { closed += 1 }
        defer { notice.close() }
        for theme in [ColorTheme.light, .sting] {
            try PreviewSurfaces.export(
                notice, name: "dialog-confirm-\(theme.rawValue)", theme: theme, device: device,
                output: output)
        }
        notice.handle(HitRegion(Rect(0, 0, 1, 1), .choice, "1"))
        notice.handle(HitRegion(Rect(0, 0, 1, 1), .choice, "1"))
        precondition(
            chosen == [1] && closed == 1,
            "Choice must resolve before a reentrant close, exactly once")
        var defaultChoice: Int?
        let safe = try NoticeWindow(
            title: "Remove entry?", message: "Review before continuing.",
            choices: ["Remove", "Cancel"], destructiveIndex: 0,
            confirmationKeys: ConfirmationKeys(affirmative: 0, negative: 1)
        ) { defaultChoice = $0 }
        defer { safe.close() }
        key(36, "\r", in: safe)
        precondition(defaultChoice == 1, "Return must activate the focused cancellation action")
        var keyboardChoice: Int?
        let custom = try NoticeWindow(
            title: "Review", message: "Named keys", choices: ["Keep working", "Proceed"],
            confirmationKeys: ConfirmationKeys(
                affirmative: 1, negative: 0, affirmativeKey: "a", negativeKey: "c")
        ) { keyboardChoice = $0 }
        defer { custom.close() }
        key(0, "a", modifiers: [.command], in: custom)
        precondition(keyboardChoice == nil)
        key(0, "a", in: custom)
        precondition(keyboardChoice == 1)

        let remote = ResourceNode(
            title: "Research machine", content: .machine(host: "research@host.example"))
        let snapshot = WorkspaceSnapshot(nodes: [remote])
        let removal = RemovalPrompt(node: remote, snapshot: snapshot)
        let removalWindow = try NoticeWindow(
            title: removal.title, message: removal.message, choices: ["Cancel", removal.action],
            destructiveIndex: 1, confirmationKeys: ConfirmationKeys(affirmative: 1, negative: 0),
            removal: removal)
        defer { removalWindow.close() }
        try PreviewSurfaces.export(
            removalWindow, name: "dialog-remote-removal-light", theme: .light, device: device,
            output: output)
        precondition(
            PreviewSurfaces.frame(removalWindow).hits.contains {
                $0.action == .feedbackStatus
                    && $0.value.contains("Remote files and SSH configuration are kept")
            })

        let message =
            (0..<40).map { "Review item \($0). Keep its captured input visible." }.joined(
                separator: "\n\n") + "\n\nLast review marker."
        let long = try NoticeWindow(
            title: "Long review", message: message,
            choices: ["Choose Folder…", "Open Settings", "Keep Editing"])
        defer { long.close() }
        let first = PreviewSurfaces.frame(long)
        precondition(!text(first).contains("Last review marker"))
        long.scroll(1_000_000)
        let bottom = PreviewSurfaces.frame(long)
        precondition(text(bottom).contains("Last review marker"))
        precondition(
            first.hits.filter { $0.action == .choice }.map(\.rect)
                == bottom.hits.filter { $0.action == .choice }.map(\.rect))
        long.scroll(1_000_000)
        precondition(
            text(PreviewSurfaces.frame(long)) == text(bottom), "Scrolling must stop at the final content row")
        try PreviewSurfaces.export(
            long, name: "dialog-long-bottom-light", theme: .light, device: device, output: output)
        key(115, "", in: long)
        precondition(!text(PreviewSurfaces.frame(long)).contains("Last review marker"))
        let review = try NoticeWindow(
            title: "Review tool arguments",
            message: (0..<60).map {
                "  \"input-\($0)\": \"Captured details to review before approval\""
            }.joined(separator: ",\n"), choices: ["Allow once", "Cancel"],
            confirmationKeys: ConfirmationKeys(affirmative: 0, negative: 1), preformatted: true)
        defer { review.close() }
        review.scroll(1_000_000)
        precondition(text(PreviewSurfaces.frame(review)).contains("input-59"))
        try PreviewSurfaces.export(
            review, name: "dialog-code-review-light", theme: .light, device: device, output: output)
        if let store { try await approvalOwner(store: store) }
        let animated = try NoticeWindow(
            title: "Presentation settles",
            message: "The dialog comes to rest before its timer stops.")
        let restingOrigin = animated.window!.frame.origin
        animated.showWindow(nil)
        try await wait { animated.window?.isVisible == true }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // A glass window can be ordered transparently while its backdrop
            // is preparing. Measure motion after presentation actually starts.
            try await wait {
                animated.window!.alphaValue > 0
                    && animated.window!.frame.origin.y > restingOrigin.y - 8
            }
        }
        try await wait {
            animated.window?.alphaValue == 1 && animated.window?.frame.origin == restingOrigin
        }
        animated.close()
        for _ in 0..<12 {
            let dialog = try NoticeWindow(
                title: "Presentation fixture", message: "Close while the dialog is appearing.")
            let origin = dialog.window!.frame.origin
            dialog.showWindow(nil)
            try await wait { dialog.window?.isVisible == true }
            try await Task.sleep(for: .milliseconds(20))
            dialog.close()
            precondition(
                dialog.window?.isVisible == false && dialog.window?.alphaValue == 1
                    && dialog.window?.frame.origin == origin)
        }
        print(
            "Dialog native checks passed: input focus/validation, empty search, exact-once callbacks, approval ordering/default/keys, removal consequences, bounded Markdown/code scrolling, fixed actions and 12 close-during-presentation cycles"
        )
    }
    private static func approvalOwner(store: WorkspaceStore) async throws {
        let accepted = Task {
            await store.approve(
                title: "Dialog fixture acceptance", message: "Local-only callback verification")
        }
        try await wait { NSApp.windows.contains { $0.title == "Dialog fixture acceptance" } }
        let window = NSApp.windows.first { $0.title == "Dialog fixture acceptance" }!
        let controller = window.windowController as! NoticeWindow
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .choice, "0"))
        let acceptedValue = await accepted.value
        precondition(
            acceptedValue, "A positive choice must not be replaced by didClose cancellation")
        let cancelled = Task {
            await store.approve(
                title: "Dialog fixture cancellation", message: "Local-only close verification")
        }
        try await wait { NSApp.windows.contains { $0.title == "Dialog fixture cancellation" } }
        NSApp.windows.first { $0.title == "Dialog fixture cancellation" }!.close()
        let cancelledValue = await cancelled.value
        precondition(cancelledValue == false)
    }
}
