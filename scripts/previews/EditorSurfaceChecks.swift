import StingAppKit
import AppKit
import MetalKit
import ImageIO
import UniformTypeIdentifiers
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

/// Gate only writes and selected opens, while reading and committing through the
/// real offline engine. No wall-clock race is needed to reproduce newer drafts.
private actor EditorClient: WorkspaceClient {
    enum Reply: Sendable { case success, failure, cancel, wrongResource, wrongEncoding }
    let engine: WorkspaceEngine
    var textRequests: [String] = []
    var byteRequests: [Data] = []
    var textGates: [Int: CheckedContinuation<Reply, Never>] = [:]
    var byteGates: [Int: CheckedContinuation<Reply, Never>] = [:]
    var heldBinaries = Set<String>()
    var binaryGates: [String: CheckedContinuation<Void, Never>] = [:]
    var heldOpens = Set<String>()
    var openGates: [String: CheckedContinuation<Void, Never>] = [:]
    init(_ engine: WorkspaceEngine) { self.engine = engine }
    func texts() -> [String] { textRequests }
    func bytes() -> [Data] { byteRequests }
    func releaseText(_ index: Int, _ reply: Reply = .success) {
        textGates.removeValue(forKey: index)!.resume(returning: reply)
    }
    func releaseBytes(_ index: Int, _ reply: Reply = .success) {
        byteGates.removeValue(forKey: index)!.resume(returning: reply)
    }
    func holdOpen(_ id: String) { heldOpens.insert(id) }
    func isOpening(_ id: String) -> Bool { openGates[id] != nil }
    func releaseOpen(_ id: String) {
        heldOpens.remove(id)
        openGates.removeValue(forKey: id)?.resume()
    }
    func holdBinary(_ id: String) { heldBinaries.insert(id) }
    func isReadingBinary(_ id: String) -> Bool { binaryGates[id] != nil }
    func releaseBinary(_ id: String) {
        heldBinaries.remove(id)
        binaryGates.removeValue(forKey: id)?.resume()
    }
    func openBinary(_ id: String) async throws -> BinaryDocument {
        if heldBinaries.contains(id) { await withCheckedContinuation { binaryGates[id] = $0 } }
        return try await engine.openBinary(id)
    }
    func openDocument(_ id: String) async throws -> EditableDocument? {
        if heldOpens.contains(id) { await withCheckedContinuation { openGates[id] = $0 } }
        return try await engine.openDocument(id)
    }
    func saveDocument(_ document: EditableDocument, text: String) async throws -> EditableDocument {
        let index = textRequests.count
        textRequests.append(text)
        let reply = await withCheckedContinuation { textGates[index] = $0 }
        switch reply {
        case .failure:
            throw WorkspaceError.invalid("The file is unavailable. Check access, then retry.")
        case .cancel: throw CancellationError()
        case .wrongResource:
            return EditableDocument(
                resourceID: "another", originalText: text, path: document.path,
                encoding: document.encoding)
        case .wrongEncoding:
            return EditableDocument(
                resourceID: document.resourceID, originalText: text, path: document.path,
                encoding: document.encoding == .utf8 ? .utf16LE : .utf8)
        case .success: return try await engine.saveDocument(document, text: text)
        }
    }
    func saveBinary(_ document: BinaryDocument, data: Data) async throws -> BinaryDocument {
        let index = byteRequests.count
        byteRequests.append(data)
        let reply = await withCheckedContinuation { byteGates[index] = $0 }
        if case .failure = reply { throw WorkspaceError.invalid("The byte file is unavailable.") }
        if case .cancel = reply { throw CancellationError() }
        if case .wrongResource = reply {
            return BinaryDocument(
                resourceID: "another", path: document.path, bytes: data, totalBytes: data.count,
                digest: "wrong")
        }
        return try await engine.saveBinary(document, data: data)
    }
    func completeShell(resourceID: String?, directory: String, text: String, cursor: Int)
        async throws -> ShellCompletions
    {
        try await engine.completeShell(
            resourceID: resourceID, directory: directory, text: text, cursor: cursor)
    }
    func send(_ command: WorkspaceCommand) async throws -> String? {
        try await engine.send(command)
    }
    func snapshots() async -> AsyncStream<WorkspaceSnapshot> { await engine.snapshots() }
    func shutdown() async { await engine.shutdown() }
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
}

@MainActor private final class EditorFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor enum EditorSurfaceChecks {
    private static func wait(_ condition: () -> Bool, line: Int = #line) async throws {
        try await NativeCheckSupport.wait(condition, failure: WorkspaceError.invalid(
            "Editor fixture did not reach the expected state at line \(line). Visible windows: \(NSApp.windows.filter(\.isVisible).map(\.title))"
        ))
    }
    private static func waitAsync(_ condition: () async -> Bool) async throws {
        for _ in 0..<300 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Editor client did not reach the expected state")
    }
    private static func key(
        _ code: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        NativeCheckSupport.key(code, windowNumber: 0, characters: characters,
            ignoringModifiers: characters, modifiers: modifiers)
    }
    private static func prompt(_ title: String) -> NoticeWindow? {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title == title }) else {
            return nil
        }
        return (window.windowController as? NoticeWindow) ?? (window.delegate as? NoticeWindow)
    }
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-editors-" + UUID().uuidString)
        let domain = "run.lambda.sting.editors." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let binary = directory.appendingPathComponent("editable.bin")
        try Data([0, 255, 42, 127]).write(to: binary)
        let longBinary = directory.appendingPathComponent("long.bin")
        try Data(repeating: 255, count: 4096).write(to: longBinary)
        let sourceFile = directory.appendingPathComponent("access.txt")
        try Data("Original".utf8).write(to: sourceFile)
        let file = directory.appendingPathComponent("workspace.json")
        let nodes = [
            ResourceNode(id: "note", title: "Release notes", content: .note(body: "Original")),
            ResourceNode(id: "other", title: "Other notes", content: .note(body: "Other original")),
            ResourceNode(
                id: "binary", title: "Editable bytes", content: .artifact(path: binary.path)),
            ResourceNode(
                id: "long", title: "Long byte file", content: .artifact(path: longBinary.path)),
            ResourceNode(
                id: "access", title: "Access example", content: .artifact(path: sourceFile.path)),
        ]
        try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: nodes)).write(to: file)
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let engine = try WorkspaceEngine(
            file: file, projectsHome: directory,
            browsing: .init(includedDirectories: [], projectSearchDirectories: []))
        let client = EditorClient(engine)
        let store = WorkspaceStore(
            engine: client, workingDirectory: directory.path, settings: settings,
            dataDirectory: directory,
            chatGPT: ChatGPTAccount(restoreCredentials: false), notificationDefaults: defaults)
        try await wait { store.receivedFirstSnapshot }
        let window = EditorFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 420), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var closed = 0, ready = 0, completed = 0
        let editor = try DocumentEditor(
            document: try await engine.openDocument("note")!, paneID: "main", store: store
        ) { closed += 1 }
        window.contentView = editor.host
        editor.layout(NSRect(x: 0, y: 0, width: 700, height: 420))
        window.makeKeyAndOrderFront(nil)
        editor.focus(in: editor.host)
        let text = editor.scroll.documentView as! NSTextView
        func draft(_ value: String) {
            text.insertText(
                value,
                replacementRange: NSRange(location: 0, length: (text.string as NSString).length))
            text.breakUndoCoalescing()
        }
        func chrome() -> DisplayList {
            editor.toolbar.compose?(editor.toolbar.bounds.width, editor.toolbar.bounds.height)
                ?? DisplayList(width: 700, height: 44)
        }
        func export(_ name: String, _ theme: ColorTheme = .light) throws {
            var list = DisplayList(
                width: editor.host.bounds.width, height: editor.host.bounds.height)
            list.commands = chrome().commands
            try PreviewSurfaces.export(
                list, from: editor.host, name: name, theme: theme, device: device, output: output)
        }
        draft("Draft A\n\nA clean editor keeps every new change.")
        let originalSelection = NSRange(location: 3, length: 2)
        text.setSelectedRange(originalSelection)
        precondition(editor.isDirty && text.undoManager?.canUndo == true)
        window.makeFirstResponder(editor.toolbar)
        precondition(
            FocusManager.context(in: window) == .document
                && CommandFocusPolicy.allows(.save, in: FocusManager.context(in: window)))
        editor.toolbar.keyDown(with: key(48, "\t"))
        editor.toolbar.keyDown(with: key(48, "\t"))
        editor.toolbar.keyDown(with: key(48, "\t"))
        precondition(
            window.firstResponder === text, "Toolbar traversal must return to native input")
        try export("editor-modified-light")
        try export("editor-modified-sting", .sting)
        precondition(text.performKeyEquivalent(with: key(1, "s", modifiers: .command)))
        try await waitAsync { await client.texts().count == 1 }
        precondition(
            editor.isSaving && !editor.canMove
                && !chrome().hits.contains { $0.action == .editorSave })
        precondition(!editor.prepareToClose { ready += 1 })
        precondition(
            prompt("Save changes?") == nil,
            "An in-flight write queues close intent without opening another dialog")
        try export("editor-saving-before-close-light")
        draft("Draft B typed while saving")
        let selectionAfterEdit = text.selectedRange()
        await client.releaseText(0)
        try await wait { !editor.isSaving }
        precondition(
            editor.document.originalText.hasPrefix("Draft A") && text.string.hasPrefix("Draft B"))
        precondition(
            editor.isDirty && ready == 0 && closed == 0
                && text.selectedRange() == selectionAfterEdit)
        precondition(
            text.undoManager?.canUndo == true, "A save must not replace native text or clear undo")
        // Explicit repeated saves capture B; edits made afterward to C are not
        // silently folded into a pending request the user has already reviewed.
        text.undoManager?.undo()
        precondition(text.string.hasPrefix("Draft A"))
        text.undoManager?.redo()
        precondition(text.string.hasPrefix("Draft B"))
        editor.toolbar.draw()
        let saveAX = (editor.toolbar.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Save document" }!
        precondition(saveAX.accessibilityPerformPress())
        try await waitAsync { await client.texts().count == 2 }
        draft("Queued draft C")
        editor.save(completion: { completed += 1 })
        draft("Newer unsaved draft D")
        await client.releaseText(1)
        try await waitAsync { await client.texts().count == 3 }
        let submitted = await client.texts()
        precondition(
            submitted[1] == "Draft B typed while saving" && submitted[2] == "Queued draft C")
        precondition(editor.document.originalText == submitted[1] && editor.isSaving)
        await client.releaseText(2)
        try await wait { !editor.isSaving }
        precondition(
            editor.document.originalText == "Queued draft C"
                && text.string == "Newer unsaved draft D" && editor.isDirty && completed == 1)
        // Failures, cancellation and invalid server identities keep the draft,
        // baseline, selection and retry action on the same visible editor.
        for (index, reply) in [EditorClient.Reply.failure, .cancel, .wrongResource, .wrongEncoding]
            .enumerated()
        {
            let baseline = editor.document.originalText, selection = text.selectedRange()
            editor.save(closeAfter: true) { ready += 1 }
            try await waitAsync { await client.texts().count == index + 4 }
            await client.releaseText(index + 3, reply)
            try await wait { !editor.isSaving }
            precondition(
                editor.document.originalText == baseline && editor.isDirty && closed == 0
                    && ready == 0 && text.selectedRange() == selection)
            if index == 0 {
                precondition(
                    editor.status.error != nil
                        && chrome().hits.contains { $0.action == .editorSave })
                try export("editor-save-failure-light")
                try export("editor-save-failure-sting", .sting)
                editor.layout(NSRect(x: 0, y: 0, width: 180, height: 250))
                try export("editor-save-failure-narrow-light")
                editor.layout(NSRect(x: 0, y: 0, width: 700, height: 420))
            }
        }
        draft(editor.document.originalText)
        precondition(
            !editor.isDirty && editor.status == .clean,
            "Returning to the saved text clears obsolete save feedback")
        text.undoManager?.undo()
        precondition(
            text.string == "Newer unsaved draft D" && editor.isDirty && editor.status == .modified)
        // Close dialogs can be dismissed and recreated, with only one pending
        // continuation, and a subsequent save-and-close resolves exactly once.
        precondition(!editor.prepareToClose { ready += 10 })
        try await wait { prompt("Save changes?") != nil }
        let first = prompt("Save changes?")!
        first.close()
        precondition(editor.canMove)
        precondition(!editor.prepareToClose { ready += 1 })
        try await wait { prompt("Save changes?") != nil }
        let second = prompt("Save changes?")!
        precondition(second !== first)
        precondition(!editor.prepareToClose { ready += 1 } && prompt("Save changes?") === second)
        second.handle(HitRegion(Rect(0, 0, 1, 1), .choice, "1"))
        precondition(editor.canMove && ready == 0 && closed == 0)
        precondition(!editor.prepareToClose { ready += 1 })
        try await wait { prompt("Save changes?") != nil }
        prompt("Save changes?")!.handle(HitRegion(Rect(0, 0, 1, 1), .choice, "0"))
        try await waitAsync { await client.texts().count == 8 }
        await client.releaseText(7)
        try await wait { closed == 1 }
        precondition(ready == 1 && !editor.isDirty)
        editor.leave()
        editor.save()
        precondition(closed == 1 && ready == 1)

        // Cancelling the file approval starts no write and leaves native input.
        var accessClosed = 0
        let access = try DocumentEditor(
            document: try await engine.openDocument("access")!, paneID: "access", store: store
        ) { accessClosed += 1 }
        window.contentView = access.host
        access.layout(NSRect(x: 0, y: 0, width: 700, height: 420))
        let accessText = access.scroll.documentView as! NSTextView
        accessText.insertText("Access draft", replacementRange: NSRange(location: 0, length: 8))
        store.approvalMode = .ask
        access.save(closeAfter: true)
        try await wait { prompt("Save file?") != nil }
        prompt("Save file?")!.close()
        try await wait { !access.isSaving }
        let countAfterApproval = await client.texts().count
        precondition(
            countAfterApproval == 8 && access.isDirty && accessClosed == 0
                && accessText.string == "Access draft")
        precondition(!access.prepareToClose {})
        try await wait { prompt("Save changes?") != nil }
        prompt("Save changes?")!.handle(HitRegion(Rect(0, 0, 1, 1), .choice, "2"))
        precondition(accessClosed == 1)

        try await hexAndOpenOwnership(
            store: store, client: client, engine: engine, window: window, binary: binary)
        try await hexChromeWorkflow(
            store: store, client: client, window: window, output: output, device: device)
        try motionFrames(output: output, device: device)
        await settings.flush()
        await engine.shutdown()
        print(
            "Editor native checks passed: native input/undo/selection, captured serial saves, new drafts during close, failure/retry/cancellation, response identity/encoding, approval cancellation, recreated dialogs, hex safety and stale opens"
        )
    }
}

extension EditorSurfaceChecks {
    private static func hexAndOpenOwnership(
        store: WorkspaceStore, client: EditorClient, engine: WorkspaceEngine, window: NSWindow,
        binary: URL
    ) async throws {
        let direct = HexEditor(document: try await engine.openBinary("binary"), paneID: "direct")
        direct.selection = 10000
        _ = direct.key(key(0, "a"))
        _ = direct.key(key(11, "b"))
        precondition(
            direct.bytes == Data([0, 255, 42, 0xab]),
            "A bounded selection must preserve high/low nibble editing")
        direct.undo()
        precondition(direct.bytes.last == 0xaf)
        direct.undo()
        precondition(direct.bytes.last == 127)
        direct.selection = -100
        precondition(direct.selection == 0)

        store.selectedID = "binary"
        store.showSidebar = false
        store.showInspector = false
        var pane = Pane(id: "main")
        pane.open("binary", view: .hex)
        let view = try MetalWorkspaceView(store: store, initialPanes: .leaf(pane))
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 420)
        window.makeKeyAndOrderFront(nil)
        view.draw()
        store.onInsert?()
        try await wait { view.isEditingResource }
        func type(_ value: String) {
            for letter in value { view.keyDown(with: key(0, String(letter))) }
            view.draw()
        }
        type("ab")
        store.onSaveDocument?()
        try await waitAsync { await client.bytes().count == 1 }
        var ready = 0
        precondition(!view.prepareToClose { ready += 1 })
        type("cd")
        await client.releaseBytes(0)
        try await wait { store.toast?.contains("New changes remain unsaved") == true }
        precondition(view.isEditingResource && ready == 0)
        store.onSaveDocument?()
        try await waitAsync { await client.bytes().count == 2 }
        type("ef")
        store.onSaveDocument?()
        type("12")
        await client.releaseBytes(1)
        try await waitAsync { await client.bytes().count == 3 }
        let bytes = await client.bytes()
        precondition(
            bytes[0] == Data([0xab, 255, 42, 127]) && bytes[1] == Data([0xab, 0xcd, 42, 127])
                && bytes[2] == Data([0xab, 0xcd, 0xef, 127]))
        await client.releaseBytes(2)
        try await Task.sleep(for: .milliseconds(80))
        precondition(view.isEditingResource && ready == 0)
        store.onSaveDocument?()
        try await waitAsync { await client.bytes().count == 4 }
        await client.releaseBytes(3, .failure)
        try await wait {
            view.draw()
            return view.displayList.hits.contains {
                $0.action == .feedbackStatus && $0.value.contains("byte file is unavailable")
            }
        }
        precondition(view.isEditingResource && ready == 0 && store.error == nil)
        store.error = nil
        precondition(!view.prepareToClose { ready += 1 })
        try await wait { prompt("Save byte edits?") != nil }
        let first = prompt("Save byte edits?")!
        first.close()
        precondition(!view.prepareToClose { ready += 1 })
        try await wait { prompt("Save byte edits?") != nil }
        let second = prompt("Save byte edits?")!
        precondition(first !== second)
        second.handle(HitRegion(Rect(0, 0, 1, 1), .choice, "1"))
        precondition(view.isEditingResource && ready == 0)
        precondition(!view.prepareToClose { ready += 1 })
        try await wait { prompt("Save byte edits?") != nil }
        prompt("Save byte edits?")!.handle(HitRegion(Rect(0, 0, 1, 1), .choice, "0"))
        try await waitAsync { await client.bytes().count == 5 }
        await client.releaseBytes(4)
        try await wait { !view.isEditingResource }
        let committed = try Data(contentsOf: binary)
        precondition(ready == 1 && committed == Data([0xab, 0xcd, 0xef, 0x12]))

        // Superseded text opens and reads completing after a window is closed
        // cannot install an editor or take keyboard focus.
        await client.holdOpen("note")
        precondition(store.onPresentResource?("note", .text) == true)
        store.selectedID = "note"
        store.onInsert?()
        try await waitAsync { await client.isOpening("note") }
        precondition(store.onPresentResource?("other", .text) == true)
        store.selectedID = "other"
        await client.releaseOpen("note")
        try await Task.sleep(for: .milliseconds(80))
        precondition(!view.subviews.contains { $0.subviews.contains { $0 is NSScrollView } })
        // A fresh request still installs the native host and can exit cleanly.
        store.onInsert?()
        try await wait { view.subviews.contains { $0.subviews.contains { $0 is NSScrollView } } }
        let host = view.subviews.first { $0.subviews.contains { $0 is NSScrollView } }!
        let text =
            (host.subviews.first { $0 is NSScrollView } as! NSScrollView).documentView
            as! NSTextView
        precondition(text.string == "Other original" && window.firstResponder === text)
        text.keyDown(with: key(53, "\u{1b}"))
        try await wait { host.superview == nil }
        await client.holdOpen("note")
        precondition(store.onPresentResource?("note", .text) == true)
        store.selectedID = "note"
        store.onInsert?()
        try await waitAsync { await client.isOpening("note") }
        window.close()
        await client.releaseOpen("note")
        try await Task.sleep(for: .milliseconds(80))
        precondition(!view.subviews.contains { $0.subviews.contains { $0 is NSScrollView } })
        window.makeKeyAndOrderFront(nil)
        await client.holdBinary("binary")
        precondition(store.onPresentResource?("binary", .text) == true)
        store.selectedID = "binary"
        store.onInsert?()
        try await waitAsync { await client.isReadingBinary("binary") }
        window.close()
        await client.releaseBinary("binary")
        try await Task.sleep(for: .milliseconds(80))
        precondition(
            !view.isEditingResource, "A late binary read must not enter editing on a closed window")
    }
}

extension EditorSurfaceChecks {
    /// Deterministic component motion, separate from the gated real-write checks.
    private static func motionFrames(output: URL, device: MTLDevice) throws {
        var appearance = Appearance()
        appearance.selectTheme(.light)
        let renderer = try MetalBackend(device: device, appearance: appearance)
        let target = output.appendingPathComponent("native-editor-motion.gif")
        let destination = CGImageDestinationCreateWithURL(
            target as CFURL, UTType.gif.identifier as CFString, 120, nil)!
        CGImageDestinationSetProperties(
            destination,
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let byteTarget = output.appendingPathComponent("native-hex-editor-motion.gif")
        let byteDestination = CGImageDestinationCreateWithURL(
            byteTarget as CFURL, UTType.gif.identifier as CFString, 120, nil)!
        CGImageDestinationSetProperties(
            byteDestination,
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        var motion = ControlMotion()
        for index in 0..<120 {
            let time = Double(index) / 30,
                status: UIEditorStatus = index < 15 ? .modified : (index < 66 ? .saving : .saved)
            motion.beginFrame(at: time)
            let press = motion.value(
                (4..<10).contains(index) ? 1 : 0, for: "save.press", style: .press)
            let hover = motion.value(index < 15 ? 1 : 0, for: "save.hover", style: .gentle)
            let success = motion.value(status == .saved ? 1 : 0, for: "saved", style: .gentle)
            var list = DisplayList(width: 600, height: 180)
            list.fill(Rect(0, 0, 600, 180), .panel)
            UIEditorChrome.draw(
                status: status, dirty: status != .saved, closing: status == .saving,
                in: Rect(0, 0, 600, 44), at: time,
                success: success, presses: [.editorSave: press], hovers: [.editorSave: hover],
                into: &list)
            SourceTextRenderer().draw(
                text: "let message = \"Every edit stays safe.\"\nprint(message)",
                path: "example.swift", in: Rect(16, 62, 568, 96), lineNumbers: false, into: &list)
            motion.endFrame()
            renderer.frame = list
            let frame = try renderer.image(size: CGSize(width: 600, height: 180), scale: 2)
            CGImageDestinationAddImage(
                destination, frame,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 30]]
                    as CFDictionary)
            var byteList = DisplayList(width: 600, height: 180)
            byteList.fill(Rect(0, 0, 600, 180), .panel)
            var chrome = UIHexEditorState(
                status: status, dirty: status != .saved, closing: status == .saving)
            chrome.success = success
            chrome.presses = [.editorSave: press]
            chrome.hovers = [.editorSave: hover]
            UIHexEditor.draw(
                Data("Sting native editor".utf8), totalBytes: 19, selection: 2, state: chrome,
                owner: PaneControlTarget("preview", "bytes"), in: Rect(0, 0, 600, 180), at: time,
                into: &byteList)
            renderer.frame = byteList
            CGImageDestinationAddImage(
                byteDestination,
                try renderer.image(size: CGSize(width: 600, height: 180), scale: 2),
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 30]]
                    as CFDictionary)
        }
        precondition(
            CGImageDestinationFinalize(destination) && CGImageDestinationFinalize(byteDestination))
        print(target.path)
        print(byteTarget.path)
    }
}

extension EditorSurfaceChecks {
    private static func hexChromeWorkflow(
        store: WorkspaceStore, client: EditorClient, window: NSWindow, output: URL,
        device: MTLDevice
    ) async throws {
        store.selectedID = "binary"
        store.showSidebar = false
        store.showInspector = false
        var main = Pane(id: "main"), other = Pane(id: "other-pane")
        main.open("other", view: .text)
        main.open("binary", view: .hex)
        other.open("binary", view: .hex)
        let view = try MetalWorkspaceView(
            store: store, initialPanes: .split(.horizontal, 0.5, .leaf(main), .leaf(other)))
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 900, height: 480)
        window.setContentSize(view.frame.size)
        window.makeKeyAndOrderFront(nil)
        func frame() -> DisplayList {
            view.draw()
            return view.displayList
        }
        func status() -> String? {
            frame().hits.first {
                $0.action == .feedbackStatus && $0.accessibilityLabel == "Document status"
            }?.value
        }
        func hit(_ action: HitAction) -> HitRegion { frame().hits.first { $0.action == action }! }
        func export(_ name: String, _ theme: ColorTheme = .light) throws {
            try PreviewSurfaces.export(
                frame(), from: view, name: name, theme: theme, device: device, output: output)
        }
        @discardableResult func press(_ action: HitAction) -> NSAccessibilityElement {
            let target = hit(action)
            let element = (view.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }.first { $0.accessibilityLabel() == target.accessibilityLabel }!
            precondition(element.accessibilityPerformPress())
            return element
        }
        func clickByte(_ paneID: String, _ offset: Int) {
            let target = frame().hits.first { hit in
                guard hit.action == .hexSelect, let byte = HexByteTarget.decode(hit.value) else {
                    return false
                }
                return byte.owner.paneID == paneID && byte.offset == offset
            }!
            let location = view.convert(
                NSPoint(
                    x: target.rect.x + target.rect.width / 2,
                    y: target.rect.y + target.rect.height / 2), to: nil)
            let event = NSEvent.mouseEvent(
                with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)!
            view.mouseDown(with: event)
            view.mouseUp(
                with: NSEvent.mouseEvent(
                    with: .leftMouseUp, location: location, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                    pressure: 0)!)
        }
        func type(_ value: String) {
            for character in value { view.keyDown(with: key(0, String(character))) }
            _ = frame()
        }
        let start = await client.bytes().count
        store.onInsert?()
        try await wait { view.isEditingResource && status() == "Editing" }
        try export("hex-editor-clean-light")
        precondition(!frame().hits.contains { $0.action == .editorSave })
        view.keyDown(with: key(48, "\t"))
        view.keyDown(with: key(36, "\r"))
        precondition(
            !view.isEditingResource, "The bounded toolbar sequence must activate clean Done")
        store.onInsert?()
        try await wait { view.isEditingResource }
        type("f1")
        precondition(status() == "Unsaved changes")
        try export("hex-editor-modified-light")
        try export("hex-editor-modified-sting", .sting)
        let staleSave = press(.editorSave)
        try await waitAsync { await client.bytes().count == start + 1 }
        precondition(status() == "Saving…" && !frame().hits.contains { $0.action == .editorSave })
        var ready = 0
        precondition(!view.prepareToClose { ready += 1 })
        precondition(status() == "Saving before closing…")
        try export("hex-editor-saving-before-close-light")
        // Keep open cancels the window-close continuation, while the explicit
        // save continues and the returned baseline remains visible.
        view.keyDown(with: key(48, "\t"))
        view.keyDown(with: key(36, "\r"))
        precondition(status() == "Saving…")
        await client.releaseBytes(start)
        try await wait { status() == "Saved" }
        precondition(ready == 0 && view.isEditingResource)
        try export("hex-editor-saved-light")
        try export("hex-editor-saved-sting", .sting)
        precondition(staleSave.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(30))
        let writesAfterStaleSave = await client.bytes().count
        precondition(
            writesAfterStaleSave == start + 1,
            "A retained Save element cannot write after Save becomes disabled")

        // Another pane showing the same file is a separate input owner. Its
        // byte click must leave this editor's byte and nibble selection intact.
        clickByte("other-pane", 3)
        precondition(!view.isEditingResource && FocusManager.context(in: window) != .document)
        view.keyDown(with: key(0, "3"))
        store.onSaveDocument?()
        clickByte("main", 1)
        precondition(view.isEditingResource && status() == "Saved")
        precondition(
            frame().hits.contains {
                $0.action == .hexSelect && HexByteTarget.decode($0.value)?.owner.paneID == "main"
                    && $0.accessibilityLabel == "Byte 00000001, CD, selected"
            })
        let writesAfterForeignPane = await client.bytes().count
        precondition(writesAfterForeignPane == start + 1)
        type("42")
        precondition(status() == "Unsaved changes")
        precondition(
            frame().hits.contains {
                $0.action == .hexSelect
                    && HexByteTarget.decode($0.value)?.owner.paneID == "other-pane"
                    && $0.accessibilityLabel == "Byte 00000001, CD"
            }, "Read-only panes must retain the saved bytes rather than borrow another pane's draft"
        )
        press(.editorSave)
        try await waitAsync { await client.bytes().count == start + 2 }
        await client.releaseBytes(start + 1, .failure)
        try await wait { status() == "Couldn’t save" }
        precondition(
            store.error == nil && hit(.editorSave).accessibilityLabel == "Retry saving byte edits")
        let errorAX = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        precondition(
            errorAX.contains {
                $0.accessibilityRole() == .staticText
                    && ($0.accessibilityValue() as? String)?.contains("byte file is unavailable")
                        == true
            })
        try export("hex-editor-failure-light")
        try export("hex-editor-failure-sting", .sting)
        window.setContentSize(NSSize(width: 360, height: 320))
        view.frame.size = NSSize(width: 360, height: 320)
        for _ in 0..<35 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(10))
        }
        try export("hex-editor-failure-narrow-light")
        window.setContentSize(NSSize(width: 900, height: 480))
        view.frame.size = NSSize(width: 900, height: 480)
        for _ in 0..<35 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(10))
        }
        press(.editorSave)
        try await waitAsync { await client.bytes().count == start + 3 }
        await client.releaseBytes(start + 2)
        try await wait { status() == "Saved" }
        type("00")
        press(.editorSave)
        try await waitAsync { await client.bytes().count == start + 4 }
        await client.releaseBytes(start + 3, .cancel)
        try await wait { status() == "Unsaved changes" }
        precondition(store.error == nil)
        press(.editorSave)
        try await waitAsync { await client.bytes().count == start + 5 }
        await client.releaseBytes(start + 4, .wrongResource)
        try await wait { status() == "Couldn’t save" }
        view.undo(nil)
        view.undo(nil)
        precondition(
            status() == "Editing", "Undoing to the saved bytes clears obsolete error feedback")
        press(.editorDone)
        try await wait { !view.isEditingResource }
        let changedPath = URL(fileURLWithPath: store.snapshot.node("binary")!.filePath!)
        try Data([0, 255, 9, 10]).write(to: changedPath)
        store.onInsert?()
        try await wait { view.isEditingResource }
        precondition(
            frame().hits.contains {
                $0.action == .hexSelect && HexByteTarget.decode($0.value)?.owner.paneID == "main"
                    && $0.accessibilityLabel == "Byte 00000000, 00, selected"
            }, "Reopening reads the new file rather than a previous draft cache")
        press(.editorDone)
        try await wait { !view.isEditingResource }

        store.onInsert?()
        try await wait { view.isEditingResource }
        type("ab")
        let oldOwnerSave = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Save byte edits" }!
        var destinationPane = Pane(id: "destination")
        destinationPane.open("other", view: .text)
        let destination = try MetalWorkspaceView(store: store, initialPanes: .leaf(destinationPane))
        let destinationWindow = EditorFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 360), styleMask: [.borderless],
            backing: .buffered, defer: false)
        destinationWindow.isReleasedWhenClosed = false
        destinationWindow.contentView = destination
        destination.frame = NSRect(x: 0, y: 0, width: 620, height: 360)
        destinationWindow.makeKeyAndOrderFront(nil)
        destination.draw()
        defer { destinationWindow.close() }
        let inactive = main.tabs.first { $0.resourceID == "other" }!
        precondition(
            view.transferTab(
                PaneControlTarget("main", inactive.id), to: destination,
                target: PaneControlTarget("destination", destinationPane.activeTabID!)))
        view.draw()
        destination.draw()
        precondition(
            view.isEditingResource && !destination.isEditingResource,
            "Moving an inactive tab must leave the active editor in its source pane")
        precondition(
            view.transferTab(
                PaneControlTarget("main", main.activeTabID!), to: destination,
                target: PaneControlTarget("destination", destinationPane.activeTabID!)))
        destination.draw()
        precondition(destination.isEditingResource && !view.isEditingResource)
        precondition(
            destination.displayList.hits.contains {
                $0.action == .hexSelect
                    && HexByteTarget.decode($0.value)?.owner.paneID == "destination"
                    && $0.accessibilityLabel == "Byte 00000000, AB"
            }, "A transferred editor must immediately carry its draft, baseline and selection")
        precondition(oldOwnerSave.accessibilityPerformPress())
        let writesAfterTransfer = await client.bytes().count
        precondition(
            writesAfterTransfer == start + 5, "The old window no longer owns the moved editor")
        let done = (destination.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Finish byte editing" }!
        precondition(done.accessibilityPerformPress())
        try await wait { prompt("Save byte edits?") != nil }
        prompt("Save byte edits?")!.handle(HitRegion(Rect(0, 0, 1, 1), .choice, "2"))
        precondition(!destination.isEditingResource)

        // At the end of a long file, the selected row stays below the changing
        // toolbar and inside the viewport, including when a failure adds space.
        store.selectedID = "long"
        var longPane = Pane(id: "main")
        longPane.open("long", view: .hex)
        let longView = try MetalWorkspaceView(store: store, initialPanes: .leaf(longPane))
        window.contentView = longView
        window.setContentSize(NSSize(width: 520, height: 280))
        longView.frame = NSRect(x: 0, y: 0, width: 520, height: 280)
        longView.draw()
        store.onInsert?()
        try await wait { longView.isEditingResource }
        longView.keyDown(with: key(119, ""))
        longView.draw()
        func lastByte() -> HitRegion? {
            longView.draw()
            return longView.displayList.hits.first {
                $0.action == .hexSelect && HexByteTarget.decode($0.value)?.offset == 4095
            }
        }
        precondition(lastByte()?.accessibilityLabel == "Byte 00000FFF, FF, selected")
        longView.keyDown(with: key(0, "0"))
        store.onSaveDocument?()
        try await waitAsync { await client.bytes().count == start + 6 }
        await client.releaseBytes(start + 5, .failure)
        try await wait {
            longView.draw()
            return longView.displayList.hits.contains {
                $0.action == .feedbackStatus && $0.value == "Couldn’t save"
            }
        }
        let last = lastByte()!,
            headerBottom = longView.displayList.hits.first { $0.action == .editorSave }!.rect.y + 82
        precondition(
            last.rect.y >= headerBottom
                && last.rect.y + last.rect.height <= longView.bounds.height - 24)
        try PreviewSurfaces.export(
            longView.displayList, from: longView, name: "hex-editor-long-file-failure-light",
            theme: .light, device: device, output: output)
        longView.undo(nil)
        longView.keyDown(with: key(115, ""))
        longView.draw()
        precondition(
            longView.displayList.hits.contains {
                $0.action == .hexSelect && HexByteTarget.decode($0.value)?.offset == 0
                    && $0.accessibilityLabel == "Byte 00000000, FF, selected"
            })
        longView.keyDown(with: key(53, "\u{1b}"))
        precondition(!longView.isEditingResource)
    }
}
