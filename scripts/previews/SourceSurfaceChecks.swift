import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingRender
import StingRuntime
import StingProviders

@MainActor private final class SourceFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Uses the real workspace and copy adapter. The clipboard writer is captured
/// locally so keyboard, pointer and accessibility tests leave user data alone.
@MainActor enum SourceSurfaceChecks {
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-source-" + UUID().uuidString)
        let domain = "run.lambda.sting.source." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let text =
            "// Source remains literal\r\n\tlet message = \"👩🏽‍💻 café é — \(String(repeating:"read every character ",count:5))visible_tail\"\r\n"
            + (1...60).map { "let row\($0) = \($0)" }.joined(separator: "\r\n")
        let path = directory.appendingPathComponent("example.swift")
        try Data(text.utf8).write(to: path)
        let source = ResourceNode(
            id: "source", title: "example.swift", content: .textFile(path: path.path, body: text))
        let other = ResourceNode(
            id: "other", title: "Other source", content: .note(body: "A different source"))
        let file = directory.appendingPathComponent("workspace.json")
        try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: [source, other])).write(to: file)
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let engine = try WorkspaceEngine(
            file: file, projectsHome: directory,
            browsing: .init(includedDirectories: [], projectSearchDirectories: []))
        let store = WorkspaceStore(
            engine: engine, workingDirectory: directory.path, settings: settings,
            dataDirectory: directory,
            chatGPT: ChatGPTAccount(restoreCredentials: false), notificationDefaults: defaults)
        func wait(_ condition: () -> Bool) async throws {
            try await NativeCheckSupport.wait(
                condition, failure: WorkspaceError.invalid("Source fixture did not reach its state"))
        }
        try await wait { store.receivedFirstSnapshot }
        store.showSidebar = false
        store.showInspector = false
        store.selectedID = source.id
        var pane = Pane(id: "source-pane")
        pane.open(source.id)
        var copies: [String] = []
        let view = try MetalWorkspaceView(
            store: store, initialPanes: .leaf(pane), copyText: { copies.append($0) })
        let window = SourceFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 640), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 840, height: 640)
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
        try await wait { frame().hits.contains { $0.accessibility.label == "Copy source" } }
        let copy = frame().hits.first { $0.accessibility.label == "Copy source" }!
        key(48, "\t")
        precondition(
            frame().commands.contains {
                if case .roundedStroke(let rect, _, 2, let ink) = $0 {
                    rect == copy.rect.inset(-3) && ink.role == .accent
                } else {
                    false
                }
            })
        key(36, "\r")
        _ = frame()
        precondition(
            copies == [text],
            "Keyboard Copy preserves original CRLF, tabs, Unicode and offscreen text")
        precondition(
            frame().commands.contains {
                if case .centerText(_, "Copied", _, _, _) = $0 { true } else { false }
            })
        let retained = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Copy source" }!
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        _ = frame()
        precondition(copies == [text, text])
        view.mouseDown(
            with: NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: view.convert(NSPoint(x: copy.rect.x + 3, y: copy.rect.y + 3), to: nil),
                modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)!)
        precondition(copies == [text, text, text])
        for width in [840.0, 300] {
            window.setContentSize(NSSize(width: width, height: 640))
            view.frame.size = NSSize(width: width, height: 640)
            for _ in 0..<22 {
                _ = frame()
                try await Task.sleep(for: .milliseconds(16))
            }
            let list = frame(),
                document = list.textDocuments.first { $0.id.hasPrefix(pane.id + ":") }!
            precondition(document.text == text.replacingOccurrences(of: "\r\n", with: "\n"))
            precondition(
                document.lines.map(\.text).joined().contains("visible_tail"),
                "The formerly clipped line ending is now readable")
            let line = document.lines.first { $0.text.contains("let message") }!
            let selection = RenderedTextSelection()
            precondition(
                selection.begin(
                    at: CGPoint(x: line.rect.x + 5, y: line.rect.y + 5), in: list, clicks: 3,
                    extend: false))
            precondition(
                selection.selection?.selectedText == text.components(separatedBy: "\r\n")[1] + "\n",
                "Native line selection joins visual wraps using the source offsets")
            selection.selectAll(in: list, documentPrefix: pane.id + ":")
            precondition(selection.selection?.selectedText == document.text)
            let target = list.hits.first { $0.accessibility.label == "Copy source" }!
            precondition(Rect(0, 0, width, 640).contains(target.rect))
            for theme in [ColorTheme.light, .sting] {
                try PreviewSurfaces.export(
                    list, from: view, name: "source-preview-\(Int(width))-\(theme.rawValue)",
                    theme: theme, device: device, output: output)
            }
        }
        let detached = try ResourceWindowController(
            store: store, id: source.id, copyText: { copies.append($0) })
        detached.showWindow(nil)
        try await wait { detached.window?.isVisible == true }
        detached.surface.draw()
        func detachedFrame() -> DisplayList {
            var list = DisplayList(width: 760, height: 600)
            detached.render(&list, width: 760, height: 600)
            detached.surface.prepareImagePreviews(&list)
            return list
        }
        func detachedKey(_ code: UInt16, _ characters: String) {
            detached.surface.keyDown(
                with: NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: detached.window!.windowNumber, context: nil,
                    characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: code)!)
        }
        detachedKey(48, "\t")
        let detachedCopy = detachedFrame().hits.first { $0.accessibility.label == "Copy source" }!
        precondition(
            detachedFrame().commands.contains {
                if case .roundedStroke(let rect, _, 2, let ink) = $0 {
                    rect == detachedCopy.rect.inset(-3) && ink.role == .accent
                } else {
                    false
                }
            })
        detachedKey(36, "\r")
        detached.surface.draw()
        precondition(
            copies.count == 4 && copies.last == text,
            "Detached source uses the same keyboard Copy action")
        precondition(
            detachedFrame().commands.contains {
                if case .centerText(_, "Copied", _, _, _) = $0 { true } else { false }
            })
        try PreviewSurfaces.export(
            detachedFrame(), from: detached.surface, name: "source-detached-light", theme: .light,
            device: device, output: output)
        detached.close()
        precondition(store.onPresentResource?(other.id, .text) == true)
        try await wait { frame().textDocuments.contains { $0.text == "A different source" } }
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        _ = frame()
        precondition(copies.count == 4, "Retained Copy cannot copy text from a replaced source")
        let largePath = directory.appendingPathComponent("large.swift"),
            large = String(repeating: "let item = 1\n", count: 6000)
        try Data(large.utf8).write(to: largePath)
        let partialID = try await engine.send(
            .create(parentID: nil, title: "large.swift", content: .artifact(path: largePath.path)))!
        try await engine.discover(partialID)
        try await wait { store.snapshot.node(partialID)?.textPreviewTruncated == true }
        precondition(store.onPresentResource?(partialID, .text) == true)
        try await wait { frame().hits.contains { $0.accessibility.label == "Copy preview" } }
        let partial = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Copy preview" }!
        precondition(
            frame().hits.contains {
                $0.accessibility.label == "Partial source preview"
                    && $0.value.contains("Copy includes only this preview")
            })
        precondition(partial.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        _ = frame()
        precondition(
            copies.count == 5 && copies.last == store.snapshot.node(partialID)?.content.text
                && copies.last != large)
        try PreviewSurfaces.export(
            frame(), from: view, name: "source-partial-preview-light", theme: .light,
            device: device, output: output)
        window.close()
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(partial.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(
            copies.count == 5 && !window.isVisible,
            "A closed source cannot copy or reopen through retained accessibility")
        await settings.flush()
        await engine.shutdown()
        print(
            "Source native checks passed: literal wrapping, narrow panes, native logical-line/all selection, keyboard/pointer/accessibility exact Copy, copied feedback, replaced/closed ownership and clipboard isolation"
        )
    }
}
