import StingAppKit
import AppKit
import MetalKit
import ImageIO
import UniformTypeIdentifiers
import StingProtocol
import StingRender
import OneShotUICatalogSupport
import StingRuntime
import StingProviders

@MainActor private final class ResponseRecoveryWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor private final class ResponseFixture: SurfaceWindowController {
    var example = UILibrary.responseExample(0)
    var offset = 0.0
    init() throws {
        try super.init(title: "Assistant response", width: 840, height: 480)
        window?.minSize = NSSize(width: 240, height: 200)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        Notebook(root: example.root, snapshot: example.snapshot).draw(
            snapshot: example.snapshot, in: Rect(12, 58, max(0, width - 24), max(0, height - 70)),
            scroll: offset, into: &list)
    }
}

/// Production notebook, text selection, accessibility and Metal adapters with
/// local snapshots only. No model request, process or clipboard write occurs.
@MainActor enum ResponseSurfaceChecks {
    static func run(output: URL, device: MTLDevice) async throws {
        let fixture = try ResponseFixture()
        fixture.showWindow(nil)
        defer { fixture.close() }
        let actions = ChatContentActions()
        defer { actions.close() }
        func frame(
            width: Double = 840, height: Double = 480, time: Double = 0, reduced: Bool = false
        ) -> DisplayList {
            var list = DisplayList(width: width, height: height)
            fixture.render(&list, width: width, height: height)
            actions.update(&list, in: fixture.surface, at: time, reduceMotion: reduced)
            return list
        }
        let names = [
            "thinking", "writing", "failed-partial", "stopped-partial", "empty", "complete",
            "waiting",
        ]
        for index in 0..<7 {
            fixture.example = UILibrary.responseExample(index)
            for width in [320.0, 840] {
                fixture.window?.setContentSize(NSSize(width: width, height: 480))
                fixture.surface.frame.size = NSSize(width: width, height: 480)
                fixture.surface.draw()
                let list = frame(width: width),
                    status = ResponseStatus(fixture.example.snapshot.node("response.reply")!)
                let ax = (fixture.surface.accessibilityChildren() ?? []).compactMap {
                    $0 as? NSAccessibilityElement
                }
                if status.phase != .complete {
                    precondition(
                        ax.contains {
                            $0.accessibilityRole() == .staticText
                                && $0.accessibilityLabel() == status.label
                                && ($0.accessibilityValue() as? String) == status.detail
                        })
                    let hit = list.hits.first { $0.accessibility.label == status.label }!
                    precondition(
                        Rect(0, 0, width, 480).contains(hit.rect)
                            && list.hit(x: hit.rect.x + 1, y: hit.rect.y + 1) == nil,
                        "Response status is accessible text, not an input target")
                } else {
                    precondition(
                        !list.hits.contains { $0.accessibility.label == status.label },
                        "Completed output should not repeat an assistant heading")
                }
                let selection = RenderedTextSelection()
                let document = list.textDocuments.first!, line = document.lines.first!
                precondition(
                    selection.begin(
                        at: CGPoint(x: line.rect.x + 2, y: line.rect.y + 5), in: list, clicks: 3,
                        extend: false))
                precondition(
                    selection.selection?.selectedText.trimmingCharacters(
                        in: .whitespacesAndNewlines)
                        == line.text.trimmingCharacters(in: .whitespacesAndNewlines),
                    "Native line selection matches the visible text")
                selection.selectAll(in: list)
                precondition(selection.selection?.selectedText == document.text)
                for theme in [ColorTheme.light, .sting] where width == 840 || index == 2 {
                    try PreviewSurfaces.export(
                        list, from: fixture.surface,
                        name: "response-\(names[index])-\(Int(width))-\(theme.rawValue)",
                        theme: theme, device: device, output: output)
                }
            }
        }
        fixture.example = UILibrary.responseExample(1)
        var writing = frame()
        let bodyLine = writing.textDocuments.first!.lines.first { $0.text.hasPrefix("Here is") }!
        let selection = RenderedTextSelection()
        precondition(
            selection.begin(
                at: CGPoint(x: bodyLine.rect.x + 2, y: bodyLine.rect.y + 5), in: writing, clicks: 3,
                extend: false))
        let selected = selection.selection!.selectedText
        let original = fixture.example.snapshot.nodes[1].content.text
        fixture.example.snapshot.nodes[1].content = .message(
            role: .assistant, body: original + "\n\nMore of the response arrives.")
        writing = frame()
        selection.decorate(&writing)
        precondition(
            selection.selection?.selectedText == selected,
            "Appending streamed text retains the existing selection")
        fixture.example.snapshot.nodes[1].status = .complete
        writing = frame()
        selection.decorate(&writing)
        precondition(
            selection.selection?.selectedText == selected,
            "Completion changes the header without discarding selected response text")
        fixture.example.root.id = "another-conversation"
        fixture.example.snapshot.nodes[1].parentID = fixture.example.root.id
        fixture.example.snapshot.nodes[0] = fixture.example.root
        writing = frame()
        selection.decorate(&writing)
        precondition(
            !selection.hasSelection,
            "Identical text in another conversation cannot inherit a selection")
        fixture.example = UILibrary.responseExample(1)
        let first = frame(time: 0), second = frame(time: 0.25)
        func angle(_ list: DisplayList) -> Double? {
            list.commands.compactMap {
                if case .rotatedIcon(_, .spinner, _, let value) = $0 { return value }
                return nil
            }.first
        }
        precondition(actions.isAnimating && angle(first) != angle(second))
        _ = frame(time: 0.25, reduced: true)
        precondition(!actions.isAnimating)
        // A long partial response keeps its header outside the viewport after
        // scrolling. The adapter must stop its response animation clock.
        fixture.example.snapshot.nodes[1].content = .message(
            role: .assistant,
            body: String(repeating: "A retained line of the partial response.\n\n", count: 80))
        fixture.offset = 500
        let scrolled = frame(time: 0.5)
        precondition(scrolled.responseStatuses?.isEmpty != false && !actions.isAnimating)
        fixture.offset = 0
        fixture.example = UILibrary.responseExample(5)
        _ = frame(time: 0.5)
        precondition(!actions.isAnimating)
        fixture.example = UILibrary.responseExample(1)
        actions.close()
        _ = frame(time: 0.75)
        precondition(!actions.isAnimating)
        try motion(output: output, device: device)
        try await recovery(output: output, device: device)
        print(
            "Response native checks passed: all seven phases, narrow bounds, accessible status, native line/all selection, partial work, visible-only motion, Reduce Motion, completion and closure"
        )
    }
    private static func recovery(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-response-recovery-" + UUID().uuidString)
        let domain = "run.lambda.sting.response-recovery." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let root = ResourceNode(
            id: "chat", title: "Planning", content: .agent(provider: "Fixture model"))
        var question = ResourceNode(
            id: "question", parentID: root.id, title: "You",
            content: .message(role: .user, body: "Review the changes."), status: .complete)
        question.createdAt = Date(timeIntervalSince1970: 1)
        var reply = ResourceNode(
            id: "reply", parentID: question.id, title: "Assistant",
            content: .message(role: .assistant, body: "Partial response remains available."),
            status: .failed)
        reply.createdAt = Date(timeIntervalSince1970: 2)
        reply.output = "The connection ended."
        let file = directory.appendingPathComponent("workspace.json")
        try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: [root, question, reply])).write(
            to: file)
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
                condition, failure: WorkspaceError.invalid("Response recovery fixture did not reach its state"))
        }
        try await wait { store.receivedFirstSnapshot }
        store.showSidebar = false
        store.showInspector = false
        store.selectedID = root.id
        var pane = Pane(id: "response")
        pane.open(root.id)
        let view = try MetalWorkspaceView(store: store, initialPanes: .leaf(pane))
        let window = ResponseRecoveryWindow(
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
        try await wait { frame().hits.contains { $0.action == .responseCompose } }
        key(48, "\t")
        let action = frame().hits.first { $0.action == .responseCompose }!
        precondition(PaneControlTarget.decode(action.value) == PaneControlTarget(pane.id, reply.id))
        precondition(
            frame().commands.contains {
                if case .roundedStroke(let rect, _, 2, let ink) = $0 {
                    rect == action.rect.inset(-3) && ink.role == .accent
                } else {
                    false
                }
            })
        try PreviewSurfaces.export(
            frame(), from: view, name: "response-owned-recovery-light", theme: .light,
            device: device, output: output)
        let retained = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Write a follow-up" }!
        key(36, "\r")
        func field() -> NSTextView? {
            view.subviews.compactMap { $0 as? MTKView }.flatMap(\.subviews).compactMap {
                ($0 as? NSScrollView)?.documentView as? NSTextView
            }.first
        }
        try await wait { field() != nil }
        let input = field()!
        input.insertText(
            "Keep the follow-up draft.",
            replacementRange: NSRange(location: 0, length: (input.string as NSString).length))
        input.setSelectedRange(NSRange(location: 5, length: 3))
        _ = frame()
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(30))
        _ = frame()
        precondition(
            field() === input && input.string == "Keep the follow-up draft."
                && input.selectedRange() == NSRange(location: 5, length: 3))
        precondition(
            store.snapshot.nodes.filter { $0.content.kind == .message }.count == 2,
            "Recovery opens an editor and never sends a model request")
        window.close()
        store.selectedID = question.id
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(30))
        precondition(
            !window.isVisible && store.selectedID == question.id,
            "A retained response action cannot reopen a closed owner")
        await settings.flush()
        await engine.shutdown()
    }
    private static func motion(output: URL, device: MTLDevice) throws {
        let path = output.appendingPathComponent("native-response-progress.gif")
        let gif = CGImageDestinationCreateWithURL(
            path as CFURL, UTType.gif.identifier as CFString, 60, nil)!
        CGImageDestinationSetProperties(
            gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        var appearance = Appearance()
        appearance.selectTheme(.light)
        let renderer = try MetalBackend(device: device, appearance: appearance)
        for index in 0..<60 {
            let time = Double(index) / 24,
                example = UILibrary.responseExample(index < 16 ? 0 : (index < 42 ? 1 : 5))
            var list = DisplayList(width: 640, height: 220)
            list.fill(Rect(0, 0, 640, 220), .panel)
            list.text("Assistant response", 22, 18, 580, size: 16)
            Notebook(root: example.root, snapshot: example.snapshot).draw(
                snapshot: example.snapshot, in: Rect(12, 64, 616, 144), scroll: 0, into: &list)
            ResponseStatusPainter.apply(to: &list, at: time)
            renderer.frame = list
            let image = try renderer.image(size: CGSize(width: 640, height: 220), scale: 1)
            CGImageDestinationAddImage(
                gif, image,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 24]]
                    as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(gif))
        print(path.path)
    }
}
