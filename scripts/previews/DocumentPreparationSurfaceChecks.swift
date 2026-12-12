import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingRender
import StingRuntime
import StingProviders

private actor DocumentPreparationGate {
    struct Request: Sendable {
        var id: Int
        var source: String
        var width: Double
    }
    private var requests: [Request] = []
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]
    private var forced = Set<Int>(), completed = Set<Int>()
    func records() -> [Request] { requests }
    func finished(_ id: Int) -> Bool { completed.contains(id) }
    func allFinished() -> Bool { completed.count == requests.count }
    func load(_ source: String, _ width: Double) async -> MarkdownRenderer.Prepared? {
        let id = requests.count
        await withCheckedContinuation { continuation in
            requests.append(.init(id: id, source: source, width: width))
            waiting[id] = continuation
        }
        if Task.isCancelled && !forced.contains(id) {
            completed.insert(id)
            return nil
        }
        // Selected late completions deliberately ignore the cancelled owner.
        let result = await Task.detached(priority: .utility) {
            MarkdownRenderer.prepare(markdown: source, width: width)
        }.value
        completed.insert(id)
        return result
    }
    func release(_ id: Int, late: Bool = false) {
        if late { forced.insert(id) }
        waiting.removeValue(forKey: id)?.resume()
    }
    func releaseAll() {
        let values = waiting.values
        waiting.removeAll()
        for value in values { value.resume() }
    }
}

@MainActor private final class PreparedDocumentWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Owned temporary notes, gated worker completions and real native editing.
/// Clipboard and URL dispatch are captured; no providers or user files are used.
@MainActor enum DocumentPreparationSurfaceChecks {
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-prepared-documents-" + UUID().uuidString)
        let domain = "run.lambda.sting.prepared-documents." + UUID().uuidString,
            defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        func text(_ label: String) -> String {
            let heading =
                "# \(label) " + UUID().uuidString
                + "\n\n```swift\nlet name = \"\(label) café 👩🏽‍💻\"\n```\n\n[Read the guide](https://example.invalid/guide)\n\n"
            return heading
                + String(
                    repeating:
                        "### Reading notes\nA paragraph with **emphasis** and café 👩🏽‍💻.\n\n| Name | Value |\n| --- | --- |\n| Result | Ready |\n\n",
                    count: 160) + "\n\(label) ending"
        }
        let alpha = text("Alpha"), beta = text("Beta"), gamma = text("Gamma"),
            delta = text("Delta"), epsilon = text("Epsilon")
        let deltaFile = directory.appendingPathComponent("detached.md"),
            epsilonFile = directory.appendingPathComponent("default-worker.md")
        try Data(delta.utf8).write(to: deltaFile)
        try Data(epsilon.utf8).write(to: epsilonFile)
        let nodes = [
            ResourceNode(id: "notes", title: "Reading notes", content: .note(body: alpha)),
            ResourceNode(
                id: "detached", title: "Detached notes",
                content: .textFile(path: deltaFile.path, body: delta)),
            ResourceNode(
                id: "default", title: "Background reader",
                content: .textFile(path: epsilonFile.path, body: epsilon)),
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
            dataDirectory: directory, chatGPT: ChatGPTAccount(restoreCredentials: false),
            notificationDefaults: defaults)
        func wait(_ condition: () async -> Bool, line: Int = #line) async throws {
            for _ in 0..<600 {
                if await condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw WorkspaceError.invalid(
                "Prepared document fixture did not reach its state at line \(line)")
        }
        try await wait { store.receivedFirstSnapshot }
        store.showSidebar = false
        store.showInspector = false
        store.selectedID = "notes"
        let gate = DocumentPreparationGate()
        var pane = Pane(id: "reader")
        pane.open("notes")
        var copied: [String] = [], opened: [String] = []
        let view = try MetalWorkspaceView(
            store: store, initialPanes: .leaf(pane), copyText: { copied.append($0) },
            openLink: { opened.append($0.absoluteString) },
            documentLoader: { source, width in await gate.load(source, width) })
        let window = PreparedDocumentWindow(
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
        func latest(_ source: String) async -> Int? {
            await gate.records().last(where: { $0.source == source })?.id
        }
        func releaseUntilReady(_ source: String) async throws {
            for _ in 0..<600 {
                if frame().textDocuments.contains(where: {
                    $0.text.contains(source.hasPrefix("# Alpha") ? "Alpha ending" : "Beta ending")
                }) && view.documentPreparationCount == 0 {
                    return
                }
                if let id = await latest(source) { await gate.release(id) }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw WorkspaceError.invalid("The latest prepared document did not finish")
        }
        func set(_ source: String) async throws {
            let document = try await engine.openDocument("notes")!
            _ = try await engine.saveDocument(document, text: source)
            try await wait { store.snapshot.node("notes")?.content.text == source }
        }
        do {
            try await wait {
                _ = frame()
                return await gate.records().count > 0
            }
        } catch {
            let sample = frame()
            FileHandle.standardError.write(
                Data(
                    "Reader fixture state: visible=\(window.isVisible) occlusion=\(window.occlusionState.rawValue) commands=\(sample.commands.count) documents=\(sample.textDocuments.count) pending=\(view.documentPreparationCount)\n"
                        .utf8))
            throw error
        }
        precondition(
            frame().textDocuments.isEmpty
                && frame().hits.contains { $0.value.hasPrefix("Preparing document…") })
        precondition(view.documentPreparationCount == 1)
        for theme in [ColorTheme.light, .sting] {
            try PreviewSurfaces.export(
                frame(), from: view, name: "document-preparing-" + theme.rawValue, theme: theme,
                device: device, output: output)
        }
        window.setContentSize(NSSize(width: 360, height: 720))
        view.frame.size = NSSize(width: 360, height: 720)
        for _ in 0..<50 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        await gate.release(0, late: true)
        var heartbeats = 0
        try await wait {
            _ = frame()
            heartbeats += 1
            return await gate.finished(0)
        }
        precondition(
            frame().textDocuments.isEmpty,
            "An old-width completion must not become the current reader")
        try await releaseUntilReady(alpha)
        let ready = frame(), selection = RenderedTextSelection()
        selection.selectAll(in: ready, documentPrefix: "reader:")
        precondition(selection.selection?.selectedText.contains("Alpha ending") == true)
        precondition(selection.selection?.selectedText.contains("café 👩🏽‍💻") == true)
        key(48, "\t")
        key(36, "\r")
        precondition(copied == ["let name = \"Alpha café 👩🏽‍💻\"\n"])
        let retained = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Copy swift code" }!
        let link = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
            .first { $0.accessibilityRole() == .link }!
        precondition(link.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(opened == ["https://example.invalid/guide"])
        try PreviewSurfaces.export(
            frame(), from: view, name: "document-prepared-narrow-light", theme: .light,
            device: device, output: output)
        window.setContentSize(NSSize(width: 760, height: 720))
        view.frame.size = NSSize(width: 760, height: 720)
        for _ in 0..<50 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        precondition(frame().textDocuments.contains { $0.text.contains("Alpha ending") })
        precondition(frame().hits.contains { $0.value == "Updating layout…" })
        let oldWidth = await latest(alpha)!
        try PreviewSurfaces.export(
            frame(), from: view, name: "document-reflow-reading-light", theme: .light,
            device: device, output: output)
        try await set(beta)
        _ = frame()
        try await wait { await latest(beta) != nil }
        precondition(frame().textDocuments.isEmpty)
        await gate.release(oldWidth, late: true)
        try await wait {
            _ = frame()
            return await gate.finished(oldWidth)
        }
        precondition(
            frame().textDocuments.isEmpty, "A changed source cannot display previous prepared rows")
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(copied.count == 1)
        try await releaseUntilReady(beta)
        precondition(
            frame().textDocuments.contains {
                $0.text.contains("Beta ending") && !$0.text.contains("Alpha ending")
            })
        for theme in [ColorTheme.light, .sting] {
            try PreviewSurfaces.export(
                frame(), from: view, name: "document-prepared-current-" + theme.rawValue,
                theme: theme, device: device, output: output)
        }
        try await set(gamma)
        _ = frame()
        try await wait { await latest(gamma) != nil }
        let pendingEdit = await latest(gamma)!
        store.onInsert?()
        func editor() -> NSTextView? {
            var pending = view.subviews
            while let child = pending.popLast() {
                if let scroll = child as? NSScrollView,
                    let text = scroll.documentView as? NSTextView, text.isEditable
                {
                    return text
                }
                pending += child.subviews
            }
            return nil
        }
        try await wait {
            _ = frame()
            return editor() != nil
        }
        let textEditor = editor()!, draft = "Unsaved native draft café 👩🏽‍💻"
        textEditor.insertText(
            draft,
            replacementRange: NSRange(location: 0, length: (textEditor.string as NSString).length))
        let range = textEditor.selectedRange()
        precondition(view.documentPreparationCount == 0)
        await gate.release(pendingEdit, late: true)
        try await wait { return await gate.finished(pendingEdit) }
        _ = frame()
        precondition(
            textEditor.string == draft && textEditor.selectedRange() == range
                && window.firstResponder === textEditor)
        window.close()
        precondition(view.documentPreparationCount == 0)
        let detached = try ResourceWindowController(
            store: store, id: "detached",
            documentLoader: { source, width in await gate.load(source, width) })
        defer { detached.close() }
        detached.showWindow(nil)
        try await wait {
            detached.surface.draw()
            return await latest(delta) != nil
        }
        let pendingClosed = await latest(delta)!
        try PreviewSurfaces.export(
            detached, name: "document-preparing-detached-light", theme: .light, device: device,
            output: output)
        detached.close()
        precondition(detached.surface.documentPreparationCount == 0)
        await gate.release(pendingClosed, late: true)
        try await wait { await gate.finished(pendingClosed) }
        precondition(
            detached.surface.preparedDocuments.isEmpty && detached.window?.isVisible == false)
        detached.showWindow(nil)
        for _ in 0..<600 {
            detached.surface.draw()
            if let id = await latest(delta) { await gate.release(id) }
            if PreviewSurfaces.frame(detached).textDocuments.contains(where: {
                $0.text.contains("Delta ending")
            }) && detached.surface.documentPreparationCount == 0 {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            PreviewSurfaces.frame(detached).textDocuments.contains {
                $0.text.contains("Delta ending")
            })
        detached.close()
        let standard = try ResourceWindowController(store: store, id: "default")
        defer { standard.close() }
        standard.showWindow(nil)
        standard.surface.draw()
        var standardBeats = 0
        try await wait {
            standard.surface.draw()
            standardBeats += 1
            return PreviewSurfaces.frame(standard).textDocuments.contains(where: {
                $0.text.contains("Epsilon ending")
            }) && standard.surface.documentPreparationCount == 0
        }
        for theme in [ColorTheme.light, .sting] {
            try PreviewSurfaces.export(
                standard, name: "document-default-worker-" + theme.rawValue, theme: theme,
                device: device, output: output)
        }
        standard.close()
        await gate.releaseAll()
        try await wait { await gate.allFinished() }
        await settings.flush()
        await engine.shutdown()
        print(
            "Document preparation native checks passed: deferred loading, live main-thread frames during work (\(heartbeats)/\(standardBeats) beats), latest resize ownership, readable reflow, full Unicode selection, keyboard/AX exact copy/link, changed-source rejection, native draft/caret preservation, close/reopen and default background worker"
        )
    }
}
