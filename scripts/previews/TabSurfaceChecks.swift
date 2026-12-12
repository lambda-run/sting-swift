import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

@MainActor private final class TabFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor enum TabSurfaceChecks {
    private static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Tab fixture did not reach the expected state")
    }
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-tabs-" + UUID().uuidString)
        let domain = "run.lambda.sting.tabs." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let notes = (0..<18).map {
            ResourceNode(
                id: "n\($0)", parentID: "root", title: "Document \($0)",
                content: .note(body: "Review the native tab strip."))
        }
        let file = directory.appendingPathComponent("workspace.json")
        let sessions = [
            ResourceNode(
                id: "chat", parentID: "root", title: "can you please look", content: .conversation),
            ResourceNode(
                id: "plan", parentID: "chat", title: "ChatGPT plan",
                content: .message(role: .assistant, body: "Here is the plan.")),
        ]
        try WireCodec.encoder().encode(
            WorkspaceSnapshot(
                nodes: [ResourceNode(id: "root", title: "Tab workspace", content: .workspace)]
                    + notes + sessions)
        ).write(to: file)
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let engine = try WorkspaceEngine(
            file: file, projectsHome: directory,
            browsing: .init(includedDirectories: [], projectSearchDirectories: []))
        let store = WorkspaceStore(
            engine: engine, workingDirectory: directory.path, settings: settings,
            dataDirectory: directory,
            chatGPT: ChatGPTAccount(restoreCredentials: false), notificationDefaults: defaults)
        try await wait { store.receivedFirstSnapshot }
        store.showSidebar = true
        store.showInspector = false
        store.selectedID = "n17"
        var main = Pane(id: "main")
        for node in notes { main.open(node.id) }
        let tree = PaneTree.split(
            .horizontal, 0.65, .leaf(main),
            .split(
                .vertical, 0.35, .leaf(Pane(id: "nav", content: .navigation)),
                .leaf(Pane(id: "tree", content: .tree))))
        let view = try MetalWorkspaceView(store: store, initialPanes: tree)
        let window = TabFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 720), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 1200, height: 720)
        defer { window.close() }
        func frame() -> DisplayList {
            view.draw()
            return view.displayList
        }
        func selected() -> HitRegion? {
            frame().hits.first {
                $0.action == .tabSelect && $0.accessibility.checked == true
                    && PaneControlTarget.decode($0.value)?.paneID == "main"
            }
        }
        // Route through the production pane-command receiver. Global command
        // focus policy is tested separately; this fixture is not the user's app.
        func tabCommand(_ command: TabCommand) {
            store.onPaneAction?(CommandID(rawValue: command.rawValue))
            _ = frame()
        }
        func key(_ code: UInt16, _ chars: String) {
            view.keyDown(
                with: NativeCheckSupport.key(code, windowNumber: window.windowNumber, characters: chars,
                ignoringModifiers: chars))
        }
        func press(_ hit: HitRegion) async throws {
            _ = frame()
            let elements = (view.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }
            precondition(
                elements.first { $0.accessibilityLabel() == hit.accessibility.label }!
                    .accessibilityPerformPress())
            try await Task.sleep(for: .milliseconds(20))
            _ = frame()
        }
        func export(_ name: String, theme: ColorTheme = .light) throws {
            try PreviewSurfaces.export(
                frame(), from: view, name: name, theme: theme, device: device, output: output)
        }
        precondition(
            selected()?.accessibility.label?.contains("Document 17") == true,
            "Initial restoration must reveal the active tab")
        // Mouse selection must work for session tabs as well as ordinary notes.
        // Accessibility presses bypass mouseDown and cannot catch pointer regressions.
        var sessionsPane = Pane(id: "main")
        sessionsPane.open("chat")
        sessionsPane.open("plan")
        sessionsPane.activateTab(sessionsPane.tabs[0].id)
        var sessionCanvas = CanvasState()
        sessionCanvas.sidebar = false
        sessionCanvas.panes = .leaf(sessionsPane)
        sessionCanvas.activePane = "main"
        store.showSidebar = false
        store.selectedID = "chat"
        view.restoreWindowMemory(PaneLayoutMemory(state: sessionCanvas))
        for resource in ["plan", "chat", "plan"] {
            let hit = frame().hits.first {
                $0.action == .tabSelect
                    && $0.accessibility.label?.hasPrefix(
                        "Open " + (resource == "plan" ? "ChatGPT plan" : "can you please look")
                            + ",") == true
            }!
            let point = view.convert(
                NSPoint(x: hit.rect.x + hit.rect.width / 2, y: hit.rect.y + hit.rect.height / 2),
                to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: 1)!
                if type == .leftMouseDown {
                    view.mouseDown(with: event)
                } else {
                    view.mouseUp(with: event)
                }
            }
            precondition(
                store.selectedID == resource,
                "Mouse selection must retain the requested session tab")
            precondition(
                selected()?.accessibility.label?.contains(
                    resource == "plan" ? "ChatGPT plan" : "can you please look") == true)
        }
        store.showSidebar = true
        store.selectedID = "n17"
        var original = CanvasState()
        original.panes = tree
        original.activePane = "main"
        view.restoreWindowMemory(PaneLayoutMemory(state: original))
        _ = frame()
        let ax = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        precondition(
            ax.contains {
                $0.accessibilitySubrole() == .tabButtonSubrole
                    && ($0.accessibilityValue() as? NSNumber)?.boolValue == true
            })
        tabCommand(.next)
        precondition(selected()?.accessibility.label?.contains("Document 0") == true)
        tabCommand(.next)
        let pane = frame().hits.first { $0.action == .focusPane && $0.value == "main" }!.rect
        func indicator() -> Double {
            frame().commands.compactMap { command -> Double? in
                if case .rounded(let r, _, let ink) = command, r.height == 2, ink.role == .text,
                    r.x < pane.x + pane.width, r.y < pane.y + 40
                {
                    return r.x
                }
                return nil
            }.first!
        }
        var points: [Double] = []
        for _ in 0..<55 {
            points.append(indicator())
            try await Task.sleep(for: .milliseconds(16))
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(
                points.contains { $0 > points.first! + 1 && $0 < points.last! - 1 },
                "The real tab indicator must have intermediate spring positions")
        }
        try export("tabs-wide-light")
        try export("tabs-wide-sting", theme: .sting)
        view.frame.size = NSSize(width: 300, height: 720)
        window.setContentSize(view.frame.size)
        for _ in 0..<24 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        let compact = frame().hits.first {
            $0.action == .tabList && PaneControlTarget.decode($0.value)?.paneID == "main"
        }!
        precondition(
            compact.accessibility.label?.contains("Document 1") == true,
            "Compact headers must name the active tab")
        try export("tabs-compact-light")
        try await press(compact)
        try await wait { NSApp.windows.contains { $0 is NSPanel && $0.isVisible } }
        let panel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        let canvas = panel.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }.first!
        let search = canvas.subviews.compactMap { $0 as? NSTextField }.first!
        let picker = search.delegate as! ChoicePopover
        search.stringValue = "document 4"
        picker.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: search))
        _ = picker.control(
            search, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        precondition(store.selectedID == "n4")
        precondition(
            frame().hits.contains {
                $0.action == .tabList && $0.accessibility.label?.contains("Document 4") == true
            })
        let again = frame().hits.first {
            $0.action == .tabList && PaneControlTarget.decode($0.value)?.paneID == "main"
        }!
        try await press(again)
        let cancelled = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        let cancelledCanvas = cancelled.contentView!.subviews.compactMap { $0 as? SurfaceCanvas }
            .first!
        let cancelledField = cancelledCanvas.subviews.compactMap { $0 as? NSTextField }.first!
        let cancelledPicker = cancelledField.delegate as! ChoicePopover
        cancelledField.stringValue = "document 11"
        cancelledPicker.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: cancelledField))
        _ = cancelledPicker.control(
            cancelledField, textView: NSTextView(),
            doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        precondition(
            store.selectedID == "n4" && !cancelled.isVisible,
            "Cancelling tab overflow must preserve the active view")
        tabCommand(.vertical)
        window.setContentSize(NSSize(width: 1000, height: 360))
        view.frame.size = NSSize(width: 1000, height: 360)
        for _ in 0..<24 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        precondition(selected()?.accessibility.label?.contains("Document 4") == true)
        let nodesBefore = store.snapshot.nodes.count
        tabCommand(.close)
        precondition(
            store.snapshot.node("n4") != nil && store.snapshot.nodes.count == nodesBefore,
            "Closing a view must preserve its resource")
        precondition(selected() != nil)
        try export("tabs-vertical-light")
        window.setContentSize(NSSize(width: 1200, height: 720))
        view.frame.size = NSSize(width: 1200, height: 720)
        for _ in 0..<24 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        let navigation = frame().hits.first {
            $0.action == .nav && $0.value == QuickView.all.rawValue
        }!
        try await press(navigation)
        key(119, "\u{f72b}")
        let filters = frame().hits.filter { $0.action == .nav && $0.accessibility.checked == true }
        precondition(filters.count == 1 && filters[0].accessibility.label == "Artifacts")
        precondition(
            frame().hits.contains { $0.action == .settings },
            "Settings must stay accessible in a short navigation pane")
        key(115, "\u{f729}")
        precondition(
            frame().hits.contains {
                $0.action == .nav && $0.value == "all" && $0.accessibility.checked == true
            })
        key(36, "\r")
        precondition(
            frame().hits.contains {
                $0.action == .focusPane && $0.value == "tree"
                    && $0.accessibility.label?.contains("active") == true
            })
        try export("navigation-keyboard-light")
        // A shared store must send Cmd+3 to the foreground window, even after
        // a second window replaces its legacy pane-action callback.
        var cycling = Pane(id: "third")
        for id in ["n0", "n1", "n2"] { cycling.open(id) }
        var focusedState = CanvasState()
        focusedState.panes = .split(
            .horizontal, 0.3, .leaf(Pane(id: "first", content: .navigation)),
            .split(.vertical, 0.5, .leaf(Pane(id: "second", content: .tree)), .leaf(cycling)))
        focusedState.activePane = "third"
        store.selectedID = "n2"
        view.restoreWindowMemory(PaneLayoutMemory(state: focusedState))
        var background = Pane(id: "background-third")
        for id in ["n6", "n7", "n8"] { background.open(id) }
        let backgroundTree = PaneTree.split(
            .horizontal, 0.3, .leaf(Pane(id: "background-first", content: .navigation)),
            .split(
                .vertical, 0.5, .leaf(Pane(id: "background-second", content: .tree)),
                .leaf(background)))
        let backgroundView = try MetalWorkspaceView(store: store, initialPanes: backgroundTree)
        let backgroundWindow = TabFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 650), styleMask: [.borderless],
            backing: .buffered, defer: false)
        backgroundWindow.isReleasedWhenClosed = false
        backgroundWindow.contentView = backgroundView
        defer { backgroundWindow.close() }
        window.identifier = .stingWorkspace
        window.makeFirstResponder(view)

        for expected in ["n0", "n1", "n2", "n0"] {
            store.perform(CommandID(rawValue: PaneFocusCommand.third.rawValue), in: window)
            let selected = frame().hits.first {
                $0.action == .tabSelect && $0.accessibility.checked == true
                    && PaneControlTarget.decode($0.value)?.paneID == "third"
            }
            precondition(
                selected.flatMap { PaneControlTarget.decode($0.value)?.itemID }
                    == cycling.tabs.first(where: { $0.resourceID == expected })?.id,
                "Repeated Cmd+3 must cycle the focused third pane's tabs: expected \(expected), selected \(selected?.accessibility.label ?? "none"), focus \(FocusManager.context)"
            )
        }
        await settings.flush()
        await engine.shutdown()
        print(
            "Tab/native navigation checks passed: initial and resized active reveal, spring indicator, compact searchable overflow, original-tab activation, vertical layout, close without deletion, accessible roles, short navigation scrolling, Settings and keyboard filter activation"
        )
    }
}
