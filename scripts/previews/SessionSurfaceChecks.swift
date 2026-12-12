import StingAppKit
import AppKit
import MetalKit
import ImageIO
import UniformTypeIdentifiers
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

/// Hold model acknowledgements at the client boundary. Synthetic completed
/// replies move through the real offline engine; no provider is contacted.
private actor SessionClient: WorkspaceClient {
    let engine: WorkspaceEngine
    var commands: [(parent: String, text: String)] = []
    var gates: [Int: CheckedContinuation<Bool, Never>] = [:]
    var completed: [String] = []
    var shellCommands: [(parent: String, text: String)] = []
    var snapshotTask: Task<Void, Never>?
    init(_ engine: WorkspaceEngine) { self.engine = engine }
    func requests() -> [(parent: String, text: String)] { commands }
    func replies() -> [String] { completed }
    func shells() -> [(parent: String, text: String)] { shellCommands }
    func release(_ index: Int, success: Bool = true) {
        gates.removeValue(forKey: index)!.resume(returning: success)
    }
    func send(_ command: WorkspaceCommand) async throws -> String? {
        if case .shell(let parent, let text, _, _) = command {
            shellCommands.append((parent ?? "", text ?? ""))
            return nil
        }
        if case .run = command {
            throw WorkspaceError.invalid("This fixture does not execute processes")
        }
        guard case .send(let parent, let text, _, _, _, _, _) = command else {
            return try await engine.send(command)
        }
        let index = commands.count
        commands.append((parent, text))
        let accepted = await withCheckedContinuation { gates[index] = $0 }
        guard accepted else {
            throw WorkspaceError.invalid("The fixture endpoint could not accept this message.")
        }
        let user = try await engine.send(
            .create(parentID: parent, title: "You", content: .message(role: .user, body: text)))!
        let reply = try await engine.send(
            .create(
                parentID: user, title: "Assistant",
                content: .message(
                    role: .assistant, body: "Acknowledged. Your work is ready to review.")))!
        completed.append(reply)
        return reply
    }
    func completeShell(resourceID: String?, directory: String, text: String, cursor: Int)
        async throws -> ShellCompletions
    {
        try await engine.completeShell(
            resourceID: resourceID, directory: directory, text: text, cursor: cursor)
    }
    func snapshots() async -> AsyncStream<WorkspaceSnapshot> {
        let upstream = await engine.snapshots(), pair = AsyncStream<WorkspaceSnapshot>.makeStream()
        snapshotTask = Task {
            for await var snapshot in upstream {
                if Task.isCancelled { break }
                for index in snapshot.nodes.indices {
                    if case .message(.assistant, _) = snapshot.nodes[index].content {
                        snapshot.nodes[index].status = .complete
                    }
                }
                pair.continuation.yield(snapshot)
            }
            pair.continuation.finish()
        }
        return pair.stream
    }
    func shutdown() async {
        snapshotTask?.cancel()
        snapshotTask = nil
        await engine.shutdown()
    }
    func lastError() async -> String? { await engine.lastError() }
    func configureProxy(
        id: String, baseURL: String, model: String, style: ProviderFormat, key: String,
        authentication: ModelAuthentication? = nil
    ) async throws {
        try await engine.configureProxy(
            id: id, baseURL: baseURL, model: model, style: style, key: key,
            authentication: authentication)
    }
    func discover(_ id: String) async throws { try await engine.discover(id) }
    func grantFileAccess(_ bookmark: Data) async throws {
        try await engine.grantFileAccess(bookmark)
    }
    func connectChatGPT(session: ChatGPTSession) async throws {
        try await engine.connectChatGPT(session: session)
    }
    func answerHostRequest(id: String, approved: Bool) async throws {
        try await engine.answerHostRequest(id: id, approved: approved)
    }
    func openBinary(_ id: String) async throws -> BinaryDocument { try await engine.openBinary(id) }
    func saveBinary(_ document: BinaryDocument, data: Data) async throws -> BinaryDocument {
        try await engine.saveBinary(document, data: data)
    }
    func openDocument(_ id: String) async throws -> EditableDocument? {
        try await engine.openDocument(id)
    }
    func saveDocument(_ document: EditableDocument, text: String) async throws -> EditableDocument {
        try await engine.saveDocument(document, text: text)
    }

}

@MainActor private final class SessionFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor enum SessionSurfaceChecks {
    private static func wait(_ condition: () -> Bool, line: Int = #line) async throws {
        try await NativeCheckSupport.wait(
            condition, failure: WorkspaceError.invalid("Session fixture did not reach its state at line \(line)"))
    }
    private static func waitAsync(_ condition: () async -> Bool, line: Int = #line) async throws {
        for _ in 0..<300 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Session client did not reach its state at line \(line)")
    }
    private static func surface(in view: NSView) -> MTKView? {
        view.subviews.compactMap { $0 as? MTKView }.first { child in
            child.subviews.contains { ($0 as? NSScrollView)?.documentView is NSTextView }
        }
    }
    private static func editor(in surface: NSView) -> NSTextView {
        surface.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTextView }.first!
    }
    private static func key(_ code: UInt16 = 36, _ characters: String = "\r") -> NSEvent {
        NativeCheckSupport.key(code, windowNumber: 0, characters: characters,
            ignoringModifiers: characters)
    }
    private static func text(_ value: String, in editor: NSTextView) {
        editor.insertText(
            value,
            replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        editor.breakUndoCoalescing()
    }
    private static func feedback(_ surface: MTKView) -> String {
        (surface.delegate as? MetalBackend)?.frame.hits.filter { $0.action == .feedbackStatus }.map(
            \.value
        ).joined(separator: "\n") ?? ""
    }
    private static func canSend(_ surface: MTKView) -> Bool {
        (surface.delegate as? MetalBackend)?.frame.hits.contains { $0.action == .send } ?? false
    }
    private static func composeAction(_ owner: PaneControlTarget, in view: MetalWorkspaceView)
        async throws -> HitRegion
    {
        var action: HitRegion?
        try await wait {
            view.draw()
            action = view.displayList.hits.first {
                $0.action == .sessionCompose && $0.value == owner.encoded
            }
            return action != nil
        }
        guard let action else {
            throw WorkspaceError.invalid("The prepared conversation has no compose action")
        }
        return action
    }
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-sessions-" + UUID().uuidString)
        let domain = "run.lambda.sting.sessions." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        var shell = ResourceNode(
            id: "shell", title: "Command session", content: .process(command: ""))
        shell.execution = ProcessExecution(
            targetID: nil, directory: directory.path, isSession: true)
        let nodes = [
            shell,
            ResourceNode(id: "a", title: "Planning", content: .agent(provider: "Fixture model")),
            ResourceNode(id: "b", title: "Research", content: .agent(provider: "Fixture model")),
            ResourceNode(id: "note", title: "Notes", content: .note(body: "Original")),
            ResourceNode(id: "target", title: "Reference", content: .note(body: "Reference")),
        ]
        let file = directory.appendingPathComponent("workspace.json")
        try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: nodes)).write(to: file)
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let engine = try WorkspaceEngine(
            file: file, projectsHome: directory,
            browsing: .init(includedDirectories: [], projectSearchDirectories: []))
        let client = SessionClient(engine)
        let store = WorkspaceStore(
            engine: client, workingDirectory: directory.path, settings: settings,
            dataDirectory: directory,
            chatGPT: ChatGPTAccount(restoreCredentials: false), notificationDefaults: defaults)
        try await wait { store.receivedFirstSnapshot }
        store.showSidebar = false
        store.showInspector = false
        store.selectedID = "a"
        try historyArchive(in: directory)
        try await documentUndo(store: store, engine: engine)
        var main = Pane(id: "main"), side = Pane(id: "side"), target = Pane(id: "destination")
        main.open("note")
        main.open("a")
        side.open("b")
        target.open("target")
        let source = try MetalWorkspaceView(
            store: store, initialPanes: .split(.horizontal, 0.6, .leaf(main), .leaf(side)))
        let sourceWindow = SessionFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680), styleMask: [.borderless],
            backing: .buffered, defer: false)
        sourceWindow.isReleasedWhenClosed = false
        sourceWindow.contentView = source
        source.frame = NSRect(x: 0, y: 0, width: 1000, height: 680)
        sourceWindow.makeKeyAndOrderFront(nil)
        let destination = try MetalWorkspaceView(store: store, initialPanes: .leaf(target))
        let destinationWindow = SessionFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 640), styleMask: [.borderless],
            backing: .buffered, defer: false)
        destinationWindow.isReleasedWhenClosed = false
        destinationWindow.contentView = destination
        destination.frame = NSRect(x: 0, y: 0, width: 820, height: 640)
        destinationWindow.makeKeyAndOrderFront(nil)
        defer {
            sourceWindow.close()
            destinationWindow.close()
        }
        func frame(_ view: MetalWorkspaceView) -> DisplayList {
            view.draw()
            return view.displayList
        }
        func errorNoticeCount() -> Int { store.inbox.notices.filter { $0.kind == .error }.count }
        func open(_ owner: PaneControlTarget, in view: MetalWorkspaceView) async throws {
            let hit = try await composeAction(owner, in: view)
            let elements = (view.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }
            let screen = view.window!.convertToScreen(
                view.convert(
                    NSRect(
                        x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height
                    ), to: nil))
            let button = elements.first {
                $0.accessibilityLabel() == hit.accessibility.label
                    && $0.accessibilityFrame().intersects(screen)
            }!
            precondition(button.accessibilityPerformPress())
            try await wait { surface(in: view) != nil && store.selectedID == owner.itemID }
            _ = frame(view)
        }
        try export(
            source, name: "conversation-empty-light", theme: .light, device: device, output: output)
        try export(
            source, name: "conversation-empty-sting", theme: .sting, device: device, output: output)
        sourceWindow.makeKeyAndOrderFront(nil)
        source.activateWindowRouting()
        // Background notebook preparation must finish before keyboard activation.
        _ = try await composeAction(PaneControlTarget("main", "a"), in: source)
        _ = frame(source)
        source.keyDown(with: key(48, "\t"))
        source.keyDown(with: key())
        try await wait { surface(in: source) != nil }
        let input = surface(in: source)!, field = editor(in: input)
        precondition(input.window === sourceWindow)
        text("A draft carried across windows", in: field)
        let composerFrame = (input.delegate as! MetalBackend).frame
        precondition(
            composerFrame.hits.contains {
                $0.action == .composerDestination
                    && $0.accessibility.label?.contains("Planning") == true
            }, "Composer identifies the conversation being addressed")
        store.selectedID = "target"
        _ = frame(source)
        store.perform(.conversation, in: sourceWindow)
        try await wait { store.snapshot.children(of: "a").contains { $0.content == .conversation } }
        let child = store.snapshot.children(of: "a").first { $0.content == .conversation }!
        precondition(
            field.string == "A draft carried across windows" && store.selectedID == "target",
            "Creating a child keeps the current draft and selection")
        precondition(store.onPresentResource?(child.id, .automatic) == true)
        _ = frame(source)
        precondition(
            field.string == "A draft carried across windows" && store.selectedID == "target",
            "Opening a requested thread in the background preserves an authored draft")
        store.selectedID = "a"
        _ = frame(source)
        field.setSelectedRange(NSRange(location: 2, length: 5))
        let selection = field.selectedRange(), history = field.undoManager
        try await Task.sleep(for: .milliseconds(20))
        source.activateWindowRouting()
        store.onInsert?()
        _ = frame(source)
        precondition(field.selectedRange() == selection && field.undoManager === history)
        precondition(
            source.transferTab(
                PaneControlTarget("main", main.tabs.first { $0.resourceID == "note" }!.id),
                to: destination, target: PaneControlTarget("destination", target.activeTabID!)))
        _ = frame(source)
        _ = frame(destination)
        precondition(
            surface(in: source) === input && surface(in: destination) == nil
                && field.selectedRange() == selection)
        let voice = field as! DictationDraftOwner
        precondition(voice.previewDictation("A live spoken draft", levels: [0.1, 0.2]))
        precondition(
            !source.transferTab(
                PaneControlTarget("main", main.activeTabID!), to: destination,
                target: PaneControlTarget("destination", target.activeTabID!)),
            "A live utterance keeps its original input owner")
        voice.endDictationPreview()
        precondition(
            field.string == "A draft carried across windows" && field.selectedRange() == selection)
        precondition(
            source.transferTab(
                PaneControlTarget("main", main.activeTabID!), to: destination,
                target: PaneControlTarget("destination", target.activeTabID!)))
        _ = frame(destination)
        precondition(
            surface(in: source) == nil && surface(in: destination) === input
                && input.window === destinationWindow)
        precondition(field.selectedRange() == selection && field.undoManager === history)
        field.insertText("changed", replacementRange: selection)
        field.breakUndoCoalescing()
        try await Task.sleep(for: .milliseconds(20))
        field.undoManager?.undo()
        precondition(
            field.string == "A draft carried across windows",
            "Cross-window undo restored: \(field.string)")

        text("First request in Planning", in: field)
        field.keyDown(with: key())
        try await waitAsync { await client.requests().count == 1 }
        text("A newer draft typed while sending", in: field)
        field.setSelectedRange(NSRange(location: 4, length: 3))
        let pendingSelection = field.selectedRange()
        precondition(
            destination.transferTab(
                PaneControlTarget("destination", main.activeTabID!), to: source,
                target: PaneControlTarget("main", "")))
        _ = frame(source)
        precondition(
            surface(in: source) === input && input.window === sourceWindow
                && field.selectedRange() == pendingSelection)
        await client.release(0)
        try await waitAsync { await client.replies().count == 1 }
        for _ in 0..<15 {
            _ = frame(source)
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            field.string == "A newer draft typed while sending"
                && field.selectedRange() == pendingSelection && field.undoManager === history)
        try export(
            source, name: "conversation-reply-with-new-draft-light", theme: .light, device: device,
            output: output)

        text("Earlier request before switching conversations", in: field)
        field.keyDown(with: key())
        try await waitAsync { await client.requests().count == 2 }
        try await open(PaneControlTarget("side", "b"), in: source)
        precondition(surface(in: source) === input && input.frame.midX > source.bounds.midX)
        text("Research draft stays in Research", in: field)
        field.setSelectedRange(NSRange(location: 3, length: 4))
        let researchSelection = field.selectedRange()
        precondition(
            !canSend(input) && !feedback(input).contains("Sending earlier message"),
            "A pending submission must prevent duplicate sends while the draft changes conversations"
        )
        try export(
            source, name: "conversation-switched-while-sending-light", theme: .light,
            device: device, output: output)
        await client.release(1)
        try await waitAsync { await client.replies().count == 2 }
        for _ in 0..<15 {
            _ = frame(source)
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            store.selectedID == "b" && field.string == "Research draft stays in Research"
                && field.selectedRange() == researchSelection)
        precondition(!feedback(input).contains("Waiting for"))

        text("Research request which will fail after switching", in: field)
        field.keyDown(with: key())
        try await waitAsync { await client.requests().count == 3 }
        source.activateWindowRouting()
        store.selectedID = "a"
        store.onInsert?()
        _ = frame(source)
        precondition(input.frame.midX < source.bounds.midX)
        text("Planning draft after switching back", in: field)
        await client.release(2, success: false)
        try await wait { canSend(input) }
        precondition(
            store.selectedID == "a" && field.string == "Planning draft after switching back"
                && !feedback(input).contains("Couldn’t send"))
        text("A failed request before a newer draft", in: field)
        field.keyDown(with: key())
        try await waitAsync { await client.requests().count == 4 }
        text("A newer Planning draft survives failure", in: field)
        field.setSelectedRange(NSRange(location: 2, length: 3))
        let errorsBeforePlanningFailure = errorNoticeCount()
        await client.release(3, success: false)
        try await wait { errorNoticeCount() > errorsBeforePlanningFailure }
        precondition(
            field.string == "A newer Planning draft survives failure"
                && field.selectedRange() == NSRange(location: 2, length: 3))
        let savedHistory = try JSONDecoder().decode(
            ComposerMessageHistory.self, from: Data(contentsOf: store.composerHistoryURL))
        precondition(
            savedHistory.entries.contains {
                $0.text == "Research request which will fail after switching"
            })
        precondition(
            savedHistory.entries.contains { $0.text == "A failed request before a newer draft" })
        try export(
            source, name: "conversation-send-failure-new-draft-light", theme: .light,
            device: device, output: output)
        try export(
            source, name: "conversation-send-failure-new-draft-sting", theme: .sting,
            device: device, output: output)

        destination.activateWindowRouting()
        store.selectedID = "b"
        store.onInsert?()
        _ = frame(destination)
        let oldInput = surface(in: destination)!, oldField = editor(in: oldInput)
        text("Pending destination message", in: oldField)
        oldField.keyDown(with: key())
        try await waitAsync { await client.requests().count == 5 }
        text("", in: oldField)
        precondition(
            !source.transferTab(
                PaneControlTarget("main", main.activeTabID!), to: destination,
                target: PaneControlTarget("destination", "")))
        precondition(surface(in: source) === input && surface(in: destination) === oldInput)
        let errorsBeforeDestinationFailure = errorNoticeCount()
        await client.release(4, success: false)
        try await wait { errorNoticeCount() > errorsBeforeDestinationFailure }
        precondition(
            source.transferTab(
                PaneControlTarget("main", main.activeTabID!), to: destination,
                target: PaneControlTarget("destination", "")))
        _ = frame(destination)
        precondition(
            surface(in: source) == nil && surface(in: destination) === input
                && oldInput.superview == nil)
        precondition(
            destination.subviews.filter { $0 is MTKView }.count == 1,
            "Replacing an empty composer removes its old native surface")
        text("Background request", in: field)
        field.keyDown(with: key())
        try await waitAsync { await client.requests().count == 6 }
        sourceWindow.makeKeyAndOrderFront(nil)
        sourceWindow.makeFirstResponder(source)
        source.activateWindowRouting()
        store.selectedID = "b"
        _ = frame(source)
        let activeRoute = store.activeWindowRouteID
        await client.release(5)
        try await waitAsync { await client.replies().count == 3 }
        for _ in 0..<15 {
            _ = frame(destination)
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            store.selectedID == "b" && store.activeWindowRouteID == activeRoute
                && sourceWindow.firstResponder === source,
            "An inactive window may update its transcript without stealing shared selection or keyboard focus"
        )
        let backgroundReply = (await client.replies()).last!
        destination.activateWindowRouting()
        text("Request finishing after window close", in: field)
        field.keyDown(with: key())
        try await waitAsync { await client.requests().count == 7 }
        destinationWindow.close()
        store.selectedID = "note"
        await client.release(6)
        try await waitAsync { await client.replies().count == 4 }
        try await Task.sleep(for: .milliseconds(80))
        precondition(destinationWindow.isVisible == false && store.selectedID == "note")
        let finalHistory = try JSONDecoder().decode(
            ComposerMessageHistory.self, from: Data(contentsOf: store.composerHistoryURL))
        precondition(
            finalHistory.entries.contains { $0.text == "Pending destination message" },
            "A stale window cannot overwrite another window’s newer history")
        precondition(
            finalHistory.entries.contains { $0.text == "Request finishing after window close" })
        let captured = await client.requests()
        precondition(
            captured.prefix(6).map(\.parent) == ["a", "a", "b", "a", "b", "a"]
                && captured[6].parent == backgroundReply)
        try await historySnapshot(store: store)
        try await commandRecovery(store: store, client: client, output: output, device: device)
        try await closedRecovery(store: store)
        await settings.flush()
        await engine.shutdown()
        print(
            "Session native checks passed: owned empty recovery, keyboard/AX input, inactive and active tab moves, native caret/undo, pending send transfer, newer drafts, changed conversations, failed-request history, pending destination protection, old surface removal and closed-window completion"
        )
    }
}

extension SessionSurfaceChecks {
    private static func documentUndo(store: WorkspaceStore, engine: WorkspaceEngine) async throws {
        let document = try await engine.openDocument("note")!
        let editor = try DocumentEditor(
            document: document, paneID: "native-undo", store: store, closed: {})
        let first = SessionFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 320), styleMask: [.borderless],
            backing: .buffered, defer: false)
        let second = SessionFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 320), styleMask: [.borderless],
            backing: .buffered, defer: false)
        first.isReleasedWhenClosed = false
        second.isReleasedWhenClosed = false
        defer {
            first.close()
            second.close()
        }
        first.contentView = editor.host
        editor.layout(NSRect(x: 0, y: 0, width: 600, height: 320))
        first.makeKeyAndOrderFront(nil)
        let field = editor.scroll.documentView as! NSTextView
        text("A changed document", in: field)
        let undo = field.undoManager
        try await Task.sleep(for: .milliseconds(10))
        editor.host.removeFromSuperview()
        second.contentView = editor.host
        editor.layout(NSRect(x: 0, y: 0, width: 600, height: 320))
        second.makeKeyAndOrderFront(nil)
        precondition(field.undoManager === undo && undo?.canUndo == true)
        undo?.undo()
        precondition(field.string == "Original" && !editor.isDirty)
        editor.leave()
    }

    /// Compose the actual workspace Metal frame and its native composer child.
    /// Each child uses the standard renderer/text exporter; its real NSView
    /// coordinates determine placement. Carets and selections remain native-only.
    private static func export(
        _ view: MetalWorkspaceView, name: String, theme: ColorTheme, device: MTLDevice, output: URL
    ) throws {
        view.draw()
        try PreviewSurfaces.export(
            view.displayList, from: view, name: name, theme: theme, device: device, output: output)
        guard let input = surface(in: view), let backend = input.delegate as? MetalBackend else {
            return
        }
        input.draw()
        let childName = name + "-input"
        try PreviewSurfaces.export(
            backend.frame, from: input, name: childName, theme: theme, device: device,
            output: output)
        let target = output.appendingPathComponent(name + ".png")
        let base = CGImageSourceCreateImageAtIndex(
            CGImageSourceCreateWithURL(target as CFURL, nil)!, 0, nil)!
        let child = CGImageSourceCreateImageAtIndex(
            CGImageSourceCreateWithURL(
                output.appendingPathComponent(childName + ".png") as CFURL, nil)!, 0, nil)!
        let context = CGContext(
            data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        let rect = input.convert(input.bounds, to: view),
            scale = Double(base.width) / view.bounds.width
        context.draw(
            child,
            in: CGRect(
                x: rect.minX * scale, y: Double(base.height) - rect.maxY * scale,
                width: rect.width * scale, height: rect.height * scale))
        let destination = CGImageDestinationCreateWithURL(
            target as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
    }
}

extension SessionSurfaceChecks {
    private static func closedRecovery(store: WorkspaceStore) async throws {
        var pane = Pane(id: "closed")
        pane.open("b")
        let view = try MetalWorkspaceView(store: store, initialPanes: .leaf(pane))
        let window = SessionFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 420), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 620, height: 420)
        window.makeKeyAndOrderFront(nil)
        view.draw()
        defer { window.close() }
        let compose = try await composeAction(PaneControlTarget("closed", "b"), in: view)
        let action = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == compose.accessibility.label }!
        window.close()
        precondition(action.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(30))
        precondition(
            !window.isVisible && surface(in: view) == nil,
            "A retained empty-state action cannot reopen its closed window")
    }
}

extension SessionSurfaceChecks {
    private static func historyArchive(in directory: URL) throws {
        let files = FileManager.default, folder = directory.appendingPathComponent("history-checks")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("composer-history.json")
        var original = ComposerMessageHistory()
        original.record(text: "Earlier protected message", attachments: ["note"])
        try JSONEncoder().encode(original).write(
            to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let before = try files.attributesOfItem(atPath: url.path),
            readable = (try? Data(contentsOf: url)) != nil
        let loaded = try ComposerHistoryArchive.load(from: url)
        if !readable {
            let preserved = loaded.preserved!
            let after = try files.attributesOfItem(atPath: preserved.path)
            precondition(
                (before[.systemFileNumber] as? NSNumber) == (after[.systemFileNumber] as? NSNumber))
            precondition((before[.size] as? NSNumber) == (after[.size] as? NSNumber))
            precondition((before[.protectionKey] as? String) == (after[.protectionKey] as? String))
        } else {
            precondition(loaded.history.entries.contains { $0.text == "Earlier protected message" })
        }
        let first = try ComposerHistoryArchive.record(
            text: "First window message", attachments: [], merging: loaded.history, at: url)
        let second = try ComposerHistoryArchive.record(
            text: "Second window message", attachments: ["note"], merging: loaded.history, at: url)
        precondition(
            second.history.entries.contains { $0.text == "First window message" }
                && second.history.entries.contains { $0.text == "Second window message" })
        let attributes = try files.attributesOfItem(atPath: url.path)
        precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let reloaded = try JSONDecoder().decode(
            ComposerMessageHistory.self, from: Data(contentsOf: url))
        precondition(reloaded.entries.count >= 2)
        // A previously preserved archive can become readable after the OS permits
        // access. It joins current history without replacing newer entries.
        let recovered = folder.appendingPathComponent(
            "composer-history-preserved-" + UUID().uuidString + ".json")
        try JSONEncoder().encode(original).write(to: recovered, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recovered.path)
        let merged = try ComposerHistoryArchive.record(
            text: "Latest message", attachments: [], merging: first.history, at: url)
        precondition(
            merged.history.entries.contains { $0.text == "Earlier protected message" }
                && merged.history.entries.contains { $0.text == "Second window message" })
        let malformed = folder.appendingPathComponent("malformed.json"),
            bytes = Data("unfinished history fixture".utf8)
        try bytes.write(to: malformed)
        let repaired = try ComposerHistoryArchive.load(from: malformed)
        let preservedBytes = try Data(contentsOf: repaired.preserved!)
        precondition(preservedBytes == bytes && repaired.history.entries.isEmpty)
        let remaining = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        precondition(!remaining.contains { $0.pathExtension == "tmp" })
    }
}

extension SessionSurfaceChecks {
    private static func commandRecovery(
        store: WorkspaceStore, client: SessionClient, output: URL, device: MTLDevice
    ) async throws {
        var pane = Pane(id: "command")
        pane.open("shell")
        let view = try MetalWorkspaceView(store: store, initialPanes: .leaf(pane))
        let window = SessionFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 480), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 680, height: 480)
        window.makeKeyAndOrderFront(nil)
        view.draw()
        defer { window.close() }
        try export(
            view, name: "command-session-ready-light", theme: .light, device: device, output: output
        )
        let action = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Write a command" }!
        precondition(action.accessibilityPerformPress())
        try await wait { surface(in: view) != nil }
        let input = surface(in: view)!, field = editor(in: input)
        text("fixture_unknown_command", in: field)
        field.keyDown(with: key())
        try await waitAsync { await client.shells().count == 1 }
        let commands = await client.shells()
        precondition(
            commands[0].parent == "shell" && commands[0].text == "fixture_unknown_command",
            "Write a command explicitly selects command routing without model classification")
        try await wait { field.string.isEmpty }
        precondition(
            !feedback(input).contains("Command started"),
            "Successful commands must not leave a composer banner")
    }
}

extension SessionSurfaceChecks {
    private static func historySnapshot(store: WorkspaceStore) async throws {
        _ = try ComposerHistoryArchive.record(
            text: "Picker snapshot entry", attachments: [], merging: ComposerMessageHistory(),
            at: store.composerHistoryURL)
        var acknowledgement: CheckedContinuation<String?, Error>?, submissions = 0
        let composer = try FloatingComposer(
            store: store,
            operations: ComposerOperations(
                destination: { "a" },
                execute: { _ in
                    submissions += 1
                    return try await withCheckedThrowingContinuation { acknowledgement = $0 }
                }), onEscape: {})
        let window = SessionFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        window.contentView = host
        defer {
            composer.hide()
            window.close()
        }
        composer.show(relativeTo: window, targetID: "a", preferredRoute: .model)
        composer.dock(
            in: host, frame: NSRect(x: 0, y: 0, width: 800, height: composer.preferredDockHeight),
            resourceID: "a", shellID: nil)
        let input = surface(in: host)!, field = editor(in: input)
        text("Submission while history is open", in: field)
        field.keyDown(with: key())
        try await wait { acknowledgement != nil }
        text("A newer unsent draft remains recoverable", in: field)
        try await Task.sleep(for: .milliseconds(20))
        let button = composer.displayList.hits.first { $0.action == .composerHistory }!
        let point = input.convert(
            NSPoint(
                x: button.rect.x + button.rect.width / 2, y: button.rect.y + button.rect.height / 2),
            to: nil)
        input.mouseDown(
            with: NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)!)
        try await wait { NSApp.windows.contains { $0 is NSPanel && $0.isVisible } }
        let panel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        let choices = panel.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }.first!
        acknowledgement!.resume(returning: nil)
        try await wait { canSend(input) }
        precondition(panel.isVisible, "Completing a send keeps the user's open history chooser")
        choices.keyDown(with: key())
        try await wait { field.string == "Picker snapshot entry" }
        try await Task.sleep(for: .milliseconds(20))
        field.undoManager?.undo()
        precondition(
            field.string == "A newer unsent draft remains recoverable",
            "Restoring a history entry preserves native undo")
        let history = try ComposerHistoryArchive.load(from: store.composerHistoryURL).history
        precondition(
            history.entries.contains { $0.text == "Submission while history is open" }
                && history.entries.contains {
                    $0.text == "A newer unsent draft remains recoverable"
                })
        text("A hidden input cannot send", in: field)
        composer.hide()
        field.keyDown(with: key())
        try await Task.sleep(for: .milliseconds(30))
        precondition(
            submissions == 1, "A hidden input cannot submit through a retained key callback")
    }
}
