import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingRender
import StingRuntime
import StingProviders

@MainActor private final class DocumentFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Real workspace/controller events with private documents and a captured copy
/// writer. No clipboard mutation, provider request or external link activation.
@MainActor enum DocumentSurfaceChecks {
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-documents-" + UUID().uuidString)
        let domain = "run.lambda.sting.documents." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let code = "\tlet bee = \"🐝 café é\"\n"
        let duplicate =
            "### Copy examples\n\n```swift\n" + code + "```\n\n```swift\n" + code
            + "```\n\nLast document line"
        let table =
            "## Release overview\n\n| Name | State | Owner | Region | Count | Note |\n| --- | --- | --- | --- | --- | --- |\n| Preview | Ready | Alex | East | 42 | A readable value café 👩🏽‍💻 |\n\nLast document line"
        let nodes = [
            ResourceNode(id: "copies", title: "Code examples", content: .note(body: duplicate)),
            ResourceNode(id: "table", title: "Release overview", content: .note(body: table)),
            ResourceNode(id: "empty", title: "New document", content: .note(body: "")),
        ]
        let file = directory.appendingPathComponent("workspace.json")
        try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: nodes)).write(to: file)
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let engine = try WorkspaceEngine(
            file: file, projectsHome: directory,
            browsing: .init(includedDirectories: [], projectSearchDirectories: []))
        let store = WorkspaceStore(
            engine: engine, workingDirectory: directory.path, settings: settings,
            dataDirectory: directory,
            chatGPT: ChatGPTAccount(restoreCredentials: false), notificationDefaults: defaults)
        func wait(_ condition: () -> Bool, line: Int = #line) async throws {
            try await NativeCheckSupport.wait(
                condition, failure: WorkspaceError.invalid("Document fixture did not reach its state at line \(line)"))
        }
        try await wait { store.receivedFirstSnapshot }
        store.showSidebar = false
        store.showInspector = false
        store.selectedID = "copies"
        var pane = Pane(id: "document")
        pane.open("copies")
        var copied: [String] = []
        let view = try MetalWorkspaceView(
            store: store, initialPanes: .leaf(pane), copyText: { copied.append($0) })
        let window = DocumentFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 1000, height: 720)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        defer { window.close() }
        func frame() -> DisplayList {
            view.draw()
            return view.displayList
        }
        func key(_ code: UInt16, _ characters: String) {
            view.keyDown(
                with: NativeCheckSupport.key(code, windowNumber: window.windowNumber,
                characters: characters, ignoringModifiers: characters))
        }
        func focused(_ hit: HitRegion, in list: DisplayList) -> Bool {
            list.commands.contains {
                if case .roundedStroke(let rect, _, 2, let ink) = $0 {
                    rect == hit.rect.inset(-3) && ink.role == .accent
                } else {
                    false
                }
            }
        }
        try await wait { frame().hits.filter(UIDocumentControls.isCopy).count == 2 }
        let copies = frame().hits.filter(UIDocumentControls.isCopy)
        precondition(
            copies[0].value == copies[1].value && copies[0].keyboardID != copies[1].keyboardID)
        key(48, "\t")
        precondition(focused(copies[0], in: frame()) && !focused(copies[1], in: frame()))
        key(36, "\r")
        precondition(copied == [code])
        key(48, "\t")
        precondition(focused(copies[1], in: frame()) && !focused(copies[0], in: frame()))
        key(36, "\r")
        precondition(copied == [code, code])
        let retained = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Copy swift code" }!
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        _ = frame()
        precondition(copied.count == 3)
        view.mouseDown(
            with: NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: view.convert(
                    NSPoint(x: copies[1].rect.x + 3, y: copies[1].rect.y + 3), to: nil),
                modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)!)
        precondition(copied == [code, code, code, code])
        try PreviewSurfaces.export(
            frame(), from: view, name: "document-code-controls-light", theme: .light,
            device: device, output: output)
        precondition(store.onPresentResource?("table", .markdown) == true)
        try await wait {
            frame().hits.contains { $0.accessibility.label == "Copy table as tab-separated text" }
        }
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        _ = frame()
        precondition(copied.count == 4, "Replaced document controls cannot copy their old payload")
        var tableCopies: [String] = []
        for width in [1000.0, 360] {
            window.setContentSize(NSSize(width: width, height: 720))
            view.frame.size = NSSize(width: width, height: 720)
            for _ in 0..<22 {
                _ = frame()
                try await Task.sleep(for: .milliseconds(16))
            }
            let list = frame(), document = list.textDocuments.first!
            precondition(document.viewport.width <= 820)
            if width == 360 {
                precondition(
                    document.text.contains("Name: Preview") && document.text.contains("Count: 42"))
            }
            let selection = RenderedTextSelection()
            selection.selectAll(in: list, documentPrefix: pane.id + ":")
            precondition(selection.selection?.selectedText == document.text)
            let action = list.hits.first {
                $0.accessibility.label == "Copy table as tab-separated text"
            }!
            tableCopies.append(action.value)
            key(53, "\u{1b}")
            key(48, "\t")
            precondition(focused(action, in: frame()))
            key(36, "\r")
            precondition(copied.last == action.value)
            for theme in [ColorTheme.light, .sting] {
                try PreviewSurfaces.export(
                    frame(), from: view, name: "document-table-\(Int(width))-\(theme.rawValue)",
                    theme: theme, device: device, output: output)
            }
        }
        precondition(
            tableCopies[0] == tableCopies[1]
                && tableCopies[0].hasPrefix("Name\tState\tOwner\tRegion\tCount\tNote\n"))
        let detached = try ResourceWindowController(
            store: store, id: "copies", copyText: { copied.append($0) })
        detached.showWindow(nil)
        try await wait { detached.window?.isVisible == true }
        detached.surface.draw()
        func detachedKey(_ code: UInt16, _ characters: String) {
            detached.surface.keyDown(
                with: NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: detached.window!.windowNumber, context: nil,
                    characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: code)!)
        }
        for _ in 0..<2 {
            detachedKey(48, "\t")
            detachedKey(36, "\r")
        }
        precondition(copied.count == 8 && copied.suffix(2) == [code, code])
        detached.scroll(1_000_000)
        var last = DisplayList(width: 760, height: 600)
        detached.render(&last, width: 760, height: 600)
        precondition(
            last.textDocuments.first?.lines.last?.text == "Last document line",
            "The detached reader cannot scroll beyond its content into a blank view")
        try PreviewSurfaces.export(
            last, from: detached.surface, name: "document-detached-end-light", theme: .light,
            device: device, output: output)
        detached.close()
        let path = directory.appendingPathComponent("large.md"),
            large = "## Partial preview\n\n" + String(repeating: "Read this text. ", count: 5000)
        try Data(large.utf8).write(to: path)
        let partialID = try await engine.send(
            .create(parentID: nil, title: "large.md", content: .artifact(path: path.path)))!
        try await engine.discover(partialID)
        try await wait { store.snapshot.node(partialID)?.textPreviewTruncated == true }
        precondition(store.onPresentResource?(partialID, .markdown) == true)
        try await wait {
            frame().hits.contains {
                $0.action == .feedbackStatus && $0.value.contains("Partial file preview")
            }
        }
        try PreviewSurfaces.export(
            frame(), from: view, name: "document-partial-preview-light", theme: .light,
            device: device, output: output)
        precondition(store.onPresentResource?("empty", .markdown) == true)
        try await wait { frame().hits.contains { $0.action == .resourceEdit } }
        let start = frame().hits.first { $0.action == .resourceEdit }!
        precondition(start.value == PaneControlTarget(pane.id, "empty").encoded)
        let startAX = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Start writing" }!
        try PreviewSurfaces.export(
            frame(), from: view, name: "document-empty-recovery-light", theme: .light,
            device: device, output: output)
        key(53, "\u{1b}")
        key(48, "\t")
        key(36, "\r")
        func editor(in node: NSView) -> NSTextView? {
            if let text = node as? NSTextView { return text }
            for child in node.subviews { if let text = editor(in: child) { return text } }
            return nil
        }
        try await wait { editor(in: view) != nil }
        let input = editor(in: view)!
        input.insertText(
            "A draft from the empty document.",
            replacementRange: NSRange(location: 0, length: (input.string as NSString).length))
        input.setSelectedRange(NSRange(location: 2, length: 3))
        _ = frame()
        precondition(startAX.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        _ = frame()
        precondition(
            input.string == "A draft from the empty document."
                && input.selectedRange() == NSRange(location: 2, length: 3))
        window.close()
        store.selectedID = "copies"
        precondition(startAX.accessibilityPerformPress())
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(30))
        precondition(!window.isVisible && store.selectedID == "copies" && copied.count == 8)
        await settings.flush()
        await engine.shutdown()
        print(
            "Document native checks passed: distinct duplicate-code focus, keyboard/pointer/AX exact copy, responsive table/TSV, bounded columns/scroll, detached copy, partial-file notice, owned empty editing and stale/closed rejection"
        )
    }
}
