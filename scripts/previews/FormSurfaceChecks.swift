import AppKit
import MetalKit
import StingProtocol
import StingRender

@MainActor private final class FormFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor enum FormSurfaceChecks {
    private static func wait(_ condition: () -> Bool, line: Int = #line) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid(
            "Native form fixture did not reach the expected state at line \(line)")
    }
    private static func messages(_ list: DisplayList) -> String {
        list.hits.filter { $0.action == .feedbackStatus }.map(\.value).joined(separator: "\n")
    }
    private static func key(
        _ code: UInt16 = 36, modifiers: NSEvent.ModifierFlags = [], window: NSWindow
    ) -> NSEvent {
        NativeCheckSupport.key(code, windowNumber: window.windowNumber, characters: "\r",
            ignoringModifiers: "\r", modifiers: modifiers)
    }
    private static func editor(in view: NSView) -> NSTextView {
        view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTextView }.first!
    }
    static func run(store: WorkspaceStore, output: URL, device: MTLDevice) async throws {
        try await composer(store: store, output: output, device: device)
    }
    private static func composer(store: WorkspaceStore, output: URL, device: MTLDevice) async throws
    {
        try await wait { store.snapshot.primaryWorkspace != nil }
        var commands: [WorkspaceCommand] = [], requests: [CheckedContinuation<String?, Error>] = []
        let composer = try FloatingComposer(
            store: store,
            operations: ComposerOperations(
                destination: { "fixture-destination" },
                execute: { command in
                    commands.append(command)
                    return try await withCheckedThrowingContinuation { requests.append($0) }
                }), onEscape: {})
        defer { composer.hide() }
        let window = FormFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
        window.contentView = host
        defer { window.close() }
        composer.onDockChanged = { [weak composer] in
            guard let composer, composer.isDocked else { return }
            composer.layoutDock(
                NSRect(x: 0, y: 0, width: 900, height: composer.preferredDockHeight))
        }
        composer.show(
            relativeTo: window, targetID: store.snapshot.primaryWorkspace!.id,
            preferredRoute: .shell)
        composer.dock(
            in: host, frame: NSRect(x: 0, y: 0, width: 900, height: composer.preferredDockHeight),
            resourceID: store.snapshot.primaryWorkspace!.id, shellID: nil)
        let view = host.subviews.first { $0 is MTKView }!, editor = editor(in: view)
        func change(_ value: String) {
            editor.string = value
            composer.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        }
        change("printf first-fixture")
        let baseHeight = composer.preferredDockHeight
        editor.keyDown(with: key(window: window))
        editor.keyDown(with: key(window: window))
        try await wait { requests.count == 1 }
        precondition(composer.preferredDockHeight == baseHeight && editor.isEditable)
        precondition(
            messages(composer.displayList).isEmpty
                && !composer.displayList.hits.contains { $0.action == .send },
            "A pending send disables duplicate submission without adding a composer banner")
        try PreviewSurfaces.export(
            composer.displayList, from: view, name: "composer-loading-light", theme: .light,
            device: device, output: output)
        change("printf newer-draft")
        requests[0].resume(
            throwing: WorkspaceError.invalid(
                "The fixture endpoint is unavailable. Try sending again."))
        try await wait {
            store.inbox.notices.contains {
                $0.title == "Message wasn’t sent" && $0.detail.contains("fixture endpoint")
            }
        }
        precondition(editor.string == "printf newer-draft" && editor.isEditable)
        try PreviewSurfaces.export(
            composer.displayList, from: view, name: "composer-error-light", theme: .light,
            device: device, output: output)
        precondition(
            messages(composer.displayList).isEmpty,
            "Submission failures belong in the notification inbox")
        precondition(editor.string == "printf newer-draft")
        editor.keyDown(with: key(window: window))
        try await wait { requests.count == 2 }
        change("printf next-draft")
        requests[1].resume(returning: nil)
        try await wait { composer.displayList.hits.contains { $0.action == .send } }
        precondition(editor.string == "printf next-draft")
        // A window quit may be cancelled by another editor. Preserve both the
        // live draft and one durable history entry, even across close retries.
        precondition(composer.prepareToClose())
        precondition(editor.string == "printf next-draft")
        var closeHistory = try ComposerHistoryArchive.load(from: store.composerHistoryURL).history
        precondition(closeHistory.entries.filter { $0.text == "printf next-draft" }.count == 1)
        _ = try ComposerHistoryArchive.record(
            text: "Another window's intervening draft", attachments: [], merging: closeHistory,
            at: store.composerHistoryURL)
        precondition(composer.prepareToClose())
        closeHistory = try ComposerHistoryArchive.load(from: store.composerHistoryURL).history
        precondition(
            closeHistory.entries.filter { $0.text == "printf next-draft" }.count == 1,
            "A cancelled/retried quit must not duplicate the preserved draft")
        change("printf edited-after-cancelled-quit")
        precondition(composer.prepareToClose())
        closeHistory = try ComposerHistoryArchive.load(from: store.composerHistoryURL).history
        precondition(
            closeHistory.entries.contains { $0.text == "printf edited-after-cancelled-quit" })
        precondition(editor.string == "printf edited-after-cancelled-quit")
        change("printf next-draft")
        if case .shell(_, let command, _, _) = commands[1] {
            precondition(command == "printf newer-draft")
        } else {
            preconditionFailure("Expected captured shell command")
        }
        try PreviewSurfaces.export(
            composer.displayList, from: view, name: "composer-sent-light", theme: .light,
            device: device, output: output)
        editor.keyDown(with: key(window: window))
        try await wait { requests.count == 3 }
        window.orderOut(nil)
        composer.hide()
        requests[2].resume(throwing: WorkspaceError.invalid("Closed fixture request"))
        try await Task.sleep(for: .milliseconds(20))
        precondition(!window.isVisible && editor.isEditable)
        try await modelFeedback(
            store: store, host: host, window: window, output: output, device: device)
    }
    private static func modelFeedback(
        store: WorkspaceStore, host: NSView, window: NSWindow, output: URL, device: MTLDevice
    ) async throws {
        let workspace = store.snapshot.primaryWorkspace!.id
        let root = try await store.engine.send(
            .create(
                parentID: workspace, title: "Quota fixture",
                content: .agent(provider: BuiltinProvider.chatGPTPlan.rawValue)))!
        try await wait { store.index.node(root) != nil }
        var nextID = "quota-before-ack", submitted = 0
        var acknowledgement: CheckedContinuation<String?, Error>?
        let composer = try FloatingComposer(
            store: store,
            operations: ComposerOperations(
                destination: { root },
                execute: { _ in
                    var reply = ResourceNode(
                        id: nextID, parentID: root, title: BuiltinProvider.chatGPTPlan.rawValue,
                        content: .message(role: .assistant, body: ""),
                        status: nextID == "quota-before-ack" ? .failed : .running)
                    if reply.status == .failed {
                        reply.modelFailure = ModelRequestFailure(
                            message: "Fixture quota refusal",
                            code: ModelRequestFailure.chatGPTUsageLimitCode)
                    }
                    store.snapshot.nodes.append(reply)
                    return try await withCheckedThrowingContinuation { acknowledgement = $0 }
                }), onEscape: {})
        defer { composer.hide() }
        composer.onSubmitted = { _, _ in submitted += 1 }
        composer.onDockChanged = { [weak composer] in
            guard let composer, composer.isDocked else { return }
            composer.layoutDock(
                NSRect(x: 0, y: 0, width: 900, height: composer.preferredDockHeight))
        }
        window.makeKeyAndOrderFront(nil)
        composer.show(relativeTo: window, targetID: root, preferredRoute: .model)
        composer.dock(
            in: host, frame: NSRect(x: 0, y: 0, width: 900, height: composer.preferredDockHeight),
            resourceID: root, shellID: nil)
        let view = host.subviews.first { $0 is MTKView }!, editor = editor(in: view)
        let baseHeight = composer.preferredDockHeight
        func send(_ text: String) {
            editor.string = text
            composer.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
            editor.keyDown(with: key(window: window))
        }
        func acknowledge(_ count: Int) async throws {
            try await wait { acknowledgement != nil }
            precondition(
                messages(composer.displayList).isEmpty,
                "Model submission must not add a composer loading banner")
            precondition(
                composer.preferredDockHeight == baseHeight,
                "Model progress must not reserve composer space")
            let request = acknowledgement!
            acknowledgement = nil
            request.resume(returning: nextID)
            try await wait { submitted == count }
            composer.refresh()
        }
        func assertTranscriptStatus(_ label: String?) {
            var frame = DisplayList(width: 900, height: 1200)
            Notebook(root: store.snapshot.node(root)!, snapshot: store.snapshot)
                .draw(snapshot: store.snapshot, in: Rect(0, 0, 900, 1200), scroll: 0, into: &frame)
            if let label {
                precondition(
                    frame.hits.contains { $0.accessibility.label == label },
                    "Response state must stay inline with its chat message")
            }
            precondition(
                messages(composer.displayList).isEmpty,
                "The composer must not duplicate response progress or terminal status")
            precondition(composer.preferredDockHeight == baseHeight)
        }
        send("Check SSH connections")
        try await acknowledge(1)
        assertTranscriptStatus("Assistant · Failed")
        nextID = "quota-after-ack"
        send("Another saved request")
        try await acknowledge(2)
        assertTranscriptStatus("Assistant · Thinking")
        precondition(
            composer.displayList.hits.contains { $0.accessibility.label == "Stop current run" })
        for theme in [ColorTheme.light, .sting] {
            try PreviewSurfaces.export(
                composer.displayList, from: view, name: "composer-model-running-\(theme.rawValue)",
                theme: theme, device: device, output: output)
        }
        editor.string = "Keep this newer draft"
        composer.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        let index = store.snapshot.nodes.firstIndex { $0.id == nextID }!
        store.snapshot.nodes[index].modelFailure = ModelRequestFailure(
            message: "Fixture quota refusal", code: ModelRequestFailure.chatGPTUsageLimitCode)
        store.snapshot.nodes[index].status = .failed
        composer.refresh()
        assertTranscriptStatus("Assistant · Failed")
        precondition(
            editor.string == "Keep this newer draft",
            "An asynchronous model failure must not erase a newer draft")
        nextID = "successful-model"
        send("Try a recovered model")
        try await acknowledge(3)
        let completed = store.snapshot.nodes.firstIndex { $0.id == nextID }!
        store.snapshot.nodes[completed].content = .message(
            role: .assistant, body: "The reply is arriving inline.")
        composer.refresh()
        assertTranscriptStatus("Assistant · Writing")
        store.snapshot.nodes[completed].status = .cancelled
        composer.refresh()
        assertTranscriptStatus("Assistant · Stopped")
        store.snapshot.nodes[completed].status = .complete
        composer.refresh()
        assertTranscriptStatus(nil)
        precondition(
            !composer.displayList.hits.contains { $0.accessibility.label == "Stop current run" })
    }
}
