import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

/// A controllable file-read seam around the real workspace. All other behavior
/// stays on the production engine; gates make ownership/cancellation repeatable.
private actor ContentReadClient: WorkspaceClient {
    let engine: WorkspaceEngine
    var counts: [String: Int] = [:]
    var cancelled = Set<String>()
    var held = Set<String>()
    var gates: [String: CheckedContinuation<Void, Never>] = [:]
    init(_ engine: WorkspaceEngine) { self.engine = engine }
    func cancelNext(_ id: String) { cancelled.insert(id) }
    func hold(_ id: String) { held.insert(id) }
    func release(_ id: String) {
        held.remove(id)
        gates.removeValue(forKey: id)?.resume()
    }
    func count(_ id: String) -> Int { counts[id, default: 0] }
    func openBinary(_ id: String) async throws -> BinaryDocument {
        counts[id, default: 0] += 1
        if cancelled.remove(id) != nil { throw CancellationError() }
        if held.contains(id) { await withCheckedContinuation { gates[id] = $0 } }
        return try await engine.openBinary(id)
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
    func saveBinary(_ document: BinaryDocument, data: Data) async throws -> BinaryDocument {
        try await engine.saveBinary(document, data: data)
    }
    func openDocument(_ id: String) async throws -> EditableDocument? {
        try await engine.openDocument(id)
    }
    func saveDocument(_ document: EditableDocument, text: String) async throws -> EditableDocument {
        try await engine.saveDocument(document, text: text)
    }
    func connectChatGPT(session: ChatGPTSession) async throws {
        try await engine.connectChatGPT(session: session)
    }
    func answerHostRequest(id: String, approved: Bool) async throws {
        try await engine.answerHostRequest(id: id, approved: approved)
    }
}

@MainActor private final class ContentFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor enum ContentSurfaceChecks {
    private static func wait(_ condition: () -> Bool) async throws {
        try await NativeCheckSupport.wait(
            condition, failure: WorkspaceError.invalid("Content fixture did not reach its expected state"))
    }
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-content-" + UUID().uuidString)
        let domain = "run.lambda.sting.content." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let missing = directory.appendingPathComponent("missing.bin"),
            empty = directory.appendingPathComponent("empty.bin")
        try Data().write(to: empty)
        let binary = directory.appendingPathComponent("binary.bin")
        try Data([0, 255, 42, 127]).write(to: binary)
        let nodes = [
            ResourceNode(id: "root", title: "Content workspace", content: .workspace),
            ResourceNode(
                id: "missing", parentID: "root", title: "Unavailable binary",
                content: .artifact(path: missing.path)),
            ResourceNode(
                id: "empty", parentID: "root", title: "Empty binary",
                content: .artifact(path: empty.path)),
            ResourceNode(
                id: "chart", parentID: "root", title: "Chart preview",
                content: .note(body: "{ invalid chart JSON")),
            ResourceNode(
                id: "cancel", title: "Cancelled preview", content: .artifact(path: binary.path)),
            ResourceNode(
                id: "held", title: "Delayed preview", content: .artifact(path: binary.path)),
            ResourceNode(
                id: "edited", title: "Edit while loading", content: .artifact(path: binary.path)),
        ]
        let file = directory.appendingPathComponent("workspace.json")
        try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: nodes)).write(to: file)
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let engine = try WorkspaceEngine(
            file: file, projectsHome: directory,
            browsing: .init(includedDirectories: [], projectSearchDirectories: []))
        let client = ContentReadClient(engine)
        let store = WorkspaceStore(
            engine: client, workingDirectory: directory.path, settings: settings,
            dataDirectory: directory,
            chatGPT: ChatGPTAccount(restoreCredentials: false), notificationDefaults: defaults)
        try await wait { store.receivedFirstSnapshot }
        store.selectedID = "missing"
        store.showSidebar = false
        store.showInspector = false
        var main = Pane(id: "main")
        main.open("missing")
        var emptyPane = Pane(id: "empty-pane")
        emptyPane.open("empty")
        var chartPane = Pane(id: "chart-pane")
        chartPane.open("chart", view: .chart)
        let panes = PaneTree.split(
            .horizontal, 0.5, .leaf(main),
            .split(.vertical, 0.5, .leaf(emptyPane), .leaf(chartPane)))
        let view = try MetalWorkspaceView(store: store, initialPanes: panes)
        let window = ContentFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 1000, height: 720)
        defer { window.close() }
        func frame() -> DisplayList {
            view.draw()
            return view.displayList
        }
        func status(_ title: String) -> HitRegion? {
            frame().hits.first { $0.action == .feedbackStatus && $0.accessibility.label == title }
        }
        func export(_ name: String, theme: ColorTheme = .light) throws {
            try PreviewSurfaces.export(
                frame(), from: view, name: name, theme: theme, device: device, output: output)
        }
        func press(_ action: HitAction) async throws {
            let hit = frame().hits.first { $0.action == action }!
            let ax = (view.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }
            precondition(
                ax.first { $0.accessibilityLabel() == hit.accessibility.label }!
                    .accessibilityPerformPress())
            try await Task.sleep(for: .milliseconds(20))
        }
        try await wait { status("Couldn’t open bytes") != nil && status("Empty file") != nil }
        precondition(status("Couldn’t display chart") != nil)
        let ax = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        precondition(
            ax.contains {
                $0.accessibilityRole() == .staticText
                    && ($0.accessibilityValue() as? String) == status("Couldn’t open bytes")?.value
            }, "The complete file error must reach accessibility")
        try export("content-failure-empty-light")
        try export("content-failure-empty-sting", theme: .sting)
        // Creating the missing file does not silently retry. The visible retry
        // button owns the next attempt, even across many redraws.
        try Data([0x53, 0x74, 0x69, 0x6e, 0x67]).write(to: missing)
        for _ in 0..<25 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            status("Couldn’t open bytes") != nil
                && !frame().hits.contains { $0.action == .hexSelect })
        // Keyboard focus is scoped to the active resource pane; Escape leaves
        // the failed state alone, and Return activates the focused recovery.
        let mainHit = frame().hits.first { $0.action == .focusPane && $0.value == "main" }!
        let mainAX = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == mainHit.accessibility.label }!
        precondition(mainAX.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        func key(_ code: UInt16, _ chars: String) {
            view.keyDown(
                with: NativeCheckSupport.key(code, windowNumber: window.windowNumber, characters: chars,
                ignoringModifiers: chars))
            _ = frame()
        }
        key(48, "\t")
        let retryBox = frame().hits.first { $0.action == .resourceRetry }!.rect
        precondition(
            frame().commands.contains {
                if case .roundedStroke(let rect, _, let width, let ink) = $0 {
                    return rect == retryBox.inset(-3) && width == 2 && ink.role == .accent
                }
                return false
            }, "Tab must show a recovery focus ring")
        key(53, "\u{1b}")
        precondition(status("Couldn’t open bytes") != nil)
        key(48, "\t")
        key(36, "\r")
        try await wait { frame().hits.contains { $0.action == .hexSelect } }
        precondition(status("Couldn’t open bytes") == nil && status("Empty file") != nil)
        precondition(
            store.error == nil, "Expected preview failures belong to the pane, not a global toast")
        try export("content-retry-success-light")
        try await press(.resourceText)
        precondition(
            frame().textDocuments.contains { $0.text.contains("{ invalid chart JSON") },
            "View source must recover in the original chart pane")
        precondition(status("Couldn’t display chart") == nil)
        try export("content-chart-source-light")
        window.setContentSize(NSSize(width: 420, height: 300))
        view.frame.size = NSSize(width: 420, height: 300)
        for _ in 0..<25 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        let short = frame()
        for hit in short.hits where hit.action == .hexSelect {
            precondition(hit.rect.width >= 18 && hit.rect.height >= 16)
        }
        try export("content-narrow-light")
        // Render the production loader at a deterministic time and its reduced
        // motion fallback without using a fake alternate component.
        for reduced in [false, true] {
            var list = DisplayList(width: 420, height: 270)
            RendererRegistry().draw(
                nodes[1], snapshot: store.snapshot, in: Rect(12, 12, 396, 246), scroll: 0, at: 0.25,
                reduceMotion: reduced, into: &list)
            try PreviewSurfaces.export(
                list, from: view,
                name: reduced ? "content-loading-reduced-light" : "content-loading-light",
                theme: .light, device: device, output: output)
        }
        window.setContentSize(NSSize(width: 1000, height: 720))
        view.frame.size = NSSize(width: 1000, height: 720)
        await client.cancelNext("cancel")
        precondition(store.onPresentResource?("cancel", .hex) == true)
        try await wait { status("Couldn’t open bytes")?.value.contains("cancelled") == true }
        for _ in 0..<20 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(10))
        }
        let cancelAttempts = await client.count("cancel")
        precondition(cancelAttempts == 1, "Cancelling file access must stop automatic attempts")
        try await press(.resourceRetry)
        try await wait {
            status("Couldn’t open bytes") == nil
                && frame().hits.contains { $0.action == .hexSelect }
        }
        let retryAttempts = await client.count("cancel")
        precondition(retryAttempts == 2)
        await client.hold("held")
        precondition(store.onPresentResource?("held", .hex) == true)
        try await wait { status("Loading bytes…") != nil }
        try await Task.sleep(for: .milliseconds(20))
        func angle() -> Double? {
            frame().commands.compactMap {
                if case .rotatedIcon(_, .spinner, _, let angle) = $0 { return angle }
                return nil
            }.first
        }
        let firstAngle = angle()
        try await Task.sleep(for: .milliseconds(50))
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(firstAngle != angle())
        }
        try export("content-live-loading-light")
        store.onViewKind?(.text)
        _ = frame()
        await client.release("held")
        try await Task.sleep(for: .milliseconds(80))
        _ = frame()
        let sourceDocument = frame().textDocuments.first { $0.id.contains(":held:text:") }
        precondition(
            sourceDocument != nil, "A late preview must preserve the resource's source view")
        precondition(
            !frame().hits.contains {
                $0.action == .hexSelect && sourceDocument!.viewport.contains($0.rect)
            }, "A late preview must not switch its pane back to hex")
        await client.hold("edited")
        precondition(store.onPresentResource?("edited", .hex) == true)
        try await wait { status("Loading bytes…") != nil }
        store.onInsert?()
        // openDocument completes first and queues editing on the in-flight read.
        try await Task.sleep(for: .milliseconds(100))
        _ = frame()
        let editAttempts = await client.count("edited")
        precondition(editAttempts == 1)
        await client.release("edited")
        try await wait { view.isEditingResource }
        let completedEditAttempts = await client.count("edited")
        precondition(
            completedEditAttempts == 1, "An edit request during a read must reuse that read")
        await settings.flush()
        await engine.shutdown()
        print(
            "Content native checks passed: visible unselected previews, persistent failures, explicit retry, empty binary, chart source recovery, complete accessible errors, narrow targets, cancellation, late ownership and editing during a read"
        )
    }
}
