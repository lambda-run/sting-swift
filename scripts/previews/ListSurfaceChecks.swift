import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

@MainActor private final class ListFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor enum ListSurfaceChecks {
    private static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Resource-list fixture did not reach the expected state")
    }
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-lists-" + UUID().uuidString)
        let domain = "run.lambda.sting.lists." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        var nodes = [
            ResourceNode(id: "root", title: "Design workspace", content: .workspace),
            ResourceNode(id: "group", parentID: "root", title: "Planning", content: .folder),
        ]
        for (i, title) in ["Café launch review", "Research notes", "Launch checklist"].enumerated()
        {
            nodes.append(
                ResourceNode(
                    id: "child\(i)", parentID: "group", title: title,
                    content: .note(body: "Review the native resource components.")))
        }
        for i in 0..<18 {
            var node = ResourceNode(
                id: "tail\(i)", parentID: "root",
                title: i == 0 ? "Project summary" : "Resource \(i)",
                content: .note(body: "Fixture content"), status: i == 0 ? .complete : .idle)
            if i == 0 {
                node.content = .textFile(
                    path: "/tmp/Project `notes`/[café]/日本語/routing_report_with_a_long_name.txt",
                    body: "Fixture content")
                node.metrics = Metrics(
                    tokens: 3256, tokensPerSecond: 21.5, bytes: 4096, cpuPercent: 18,
                    memoryBytes: 64 * 1024 * 1024, processCount: 7, portCount: 3,
                    receiveBytesPerSecond: 2048, sendBytesPerSecond: 512)
            }
            if i == 1 { node.metrics.tokens = 12 }
            if i == 2 { node.metrics.tokens = 101 }
            nodes.append(node)
        }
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
        try await wait { store.receivedFirstSnapshot }
        store.showSidebar = false
        store.selectedID = "tail0"
        let panes = PaneTree.split(
            .horizontal, 0.65, .leaf(Pane(id: "tree", content: .tree)),
            .split(
                .vertical, 0.5, .leaf(Pane(id: "resource", resourceID: "tail0")),
                .leaf(Pane(id: "inspector", content: .inspector))))
        let view = try MetalWorkspaceView(store: store, initialPanes: panes)
        let window = ListFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 1100, height: 720)
        defer { window.close() }
        func frame() -> DisplayList {
            view.draw()
            return view.displayList
        }
        func row(_ id: String) -> HitRegion {
            frame().hits.first { $0.action == .select && $0.value == id }!
        }
        func press(_ label: String) {
            _ = frame()
            let elements = (view.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }
            precondition(
                elements.first { $0.accessibilityLabel() == label }!.accessibilityPerformPress())
        }
        func export(_ name: String, _ list: DisplayList, theme: ColorTheme = .light) throws {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            renderer.frame = list
            let image = try renderer.image(
                size: CGSize(width: list.width, height: list.height), scale: 2)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                .write(to: output.appendingPathComponent(name + ".png"))
        }
        func key(_ characters: String, code: UInt16) {
            view.keyDown(
                with: NativeCheckSupport.key(
                    code, windowNumber: window.windowNumber,
                    characters: characters, ignoringModifiers: characters))
        }
        precondition(
            !frame().hits.contains {
                $0.action == .resourceSort || $0.action == .resourceSortDirection
            }, "Resource rows must not have a count/sort toolbar")
        let before = row("tail0").rect.y
        press("Expand Planning")
        try await wait { frame().hits.contains { $0.action == .select && $0.value == "child0" } }
        let began = ProcessInfo.processInfo.systemUptime
        var positions: [Double] = []
        while ProcessInfo.processInfo.systemUptime - began < 0.8 {
            positions.append(row("tail0").rect.y)
            try await Task.sleep(for: .milliseconds(16))
        }
        let expanded = row("tail0").rect.y
        precondition(
            abs(expanded - before - 96) < 0.01,
            "Expanding must move existing rows by exactly three row heights")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(
                positions.contains { $0 > before + 1 && $0 < expanded - 1 },
                "Existing native resource rows must visibly spring to their new positions")
        }
        try export("workspace-resources-light", frame())
        try export("workspace-resources-sting", frame(), theme: .sting)
        let tableStatuses = frame().hits.filter { $0.action == .feedbackStatus }.map(\.value)
        precondition(
            tableStatuses.contains {
                $0.contains("Property: Tokens") && $0.contains("Value: 3.3k")
            }, "The real inspector must use the shared accessible table")
        precondition(tableStatuses.contains { $0.contains("Property: Memory") })
        press("Scroll resource details down")
        try await wait { frame().hits.contains { $0.action == .inspectorUp } }
        key("\u{f72b}", code: 119)
        let bottom = frame()
        precondition(!bottom.hits.contains { $0.action == .inspectorDown })
        precondition(
            bottom.hits.contains {
                $0.action == .copyText
                    && $0.value == nodes.first(where: { $0.id == "tail0" })!.filePath
            })
        precondition(bottom.textDocuments.contains { $0.id == "inspector:tail0:location" })
        try export("workspace-inspector-bottom-light", bottom)
        try export("workspace-inspector-bottom-sting", bottom, theme: .sting)
        key("\u{f729}", code: 115)
        precondition(!frame().hits.contains { $0.action == .inspectorUp })
        let target = row("child0")
        let point = view.convert(
            NSPoint(
                x: target.rect.x + target.rect.width * 0.45,
                y: target.rect.y + target.rect.height / 2), to: nil)
        let click = NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
            pressure: 1)!
        view.mouseDown(with: click)
        precondition(
            store.selectedID == "child0",
            "Native row clicks must dispatch the ID at the displayed row position")
        view.mouseUp(
            with: NSEvent.mouseEvent(
                with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1,
                pressure: 0)!)
        precondition(
            !frame().hits.contains { $0.action == .inspectorUp || $0.action == .inspectorDown },
            "Selecting a resource with no measurements must clear the old inspector offset and controls"
        )
        key("/", code: 44)
        try await wait { NSApp.windows.contains { $0.title == "Find resource" && $0.isVisible } }
        let prompt =
            NSApp.windows.first { $0.title == "Find resource" && $0.isVisible }!.windowController
            as! TextPromptWindow
        let field = prompt.surface.subviews.compactMap { $0 as? NSTextField }.first!
        field.stringValue = "review cafe"
        prompt.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
        _ = prompt.control(
            field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        precondition(
            frame().hits.filter { $0.action == .select }.map(\.value) == [
                "root", "group", "child0",
            ])
        key("/", code: 44)
        try await wait { NSApp.windows.contains { $0.title == "Find resource" && $0.isVisible } }
        let noMatch =
            NSApp.windows.first { $0.title == "Find resource" && $0.isVisible }!.windowController
            as! TextPromptWindow
        let query = noMatch.surface.subviews.compactMap { $0 as? NSTextField }.first!
        query.stringValue = "no-such-resource"
        noMatch.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: query))
        _ = noMatch.control(
            query, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        precondition(frame().hits.filter { $0.action == .select }.isEmpty)
        try export("workspace-resources-empty-light", frame())
        press("Clear search")
        try await wait { frame().hits.contains { $0.action == .select && $0.value == "tail0" } }
        press("Collapse Planning")
        try await wait { !frame().hits.contains { $0.action == .select && $0.value == "child0" } }
        for _ in 0..<60 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        precondition(abs(row("tail0").rect.y - before) < 0.01)
        // The shorter second navigator must own keyboard reveal and clamping.
        // A shared scroll value cannot be clamped against the first, taller pane.
        let dual = try MetalWorkspaceView(
            store: store,
            initialPanes: .split(
                .vertical, 0.7,
                .leaf(Pane(id: "tall", content: .tree)), .leaf(Pane(id: "short", content: .tree))))
        let dualWindow = ListFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 800), styleMask: [.borderless],
            backing: .buffered, defer: false)
        dualWindow.isReleasedWhenClosed = false
        dualWindow.contentView = dual
        dual.frame = NSRect(x: 0, y: 0, width: 900, height: 800)
        defer { dualWindow.close() }
        dual.draw()
        let shortRow = dual.displayList.hits.last { $0.action == .select && $0.value == "tail0" }!
        let local = dual.convert(
            NSPoint(x: shortRow.rect.x + 100, y: shortRow.rect.y + shortRow.rect.height / 2),
            to: nil)
        dual.mouseDown(
            with: NSEvent.mouseEvent(
                with: .leftMouseDown, location: local, modifierFlags: [], timestamp: 0,
                windowNumber: dualWindow.windowNumber,
                context: nil, eventNumber: 3, clickCount: 1, pressure: 1)!)
        dual.mouseUp(
            with: NSEvent.mouseEvent(
                with: .leftMouseUp, location: local, modifierFlags: [], timestamp: 0,
                windowNumber: dualWindow.windowNumber,
                context: nil, eventNumber: 4, clickCount: 1, pressure: 0)!)
        store.selectedID = "tail17"
        dual.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: dualWindow.windowNumber, context: nil,
                characters: "\u{f701}", charactersIgnoringModifiers: "\u{f701}", isARepeat: false,
                keyCode: 125)!)
        dual.draw()
        let shortViewport = dual.displayList.hits.first {
            $0.action == .focusPane && $0.value == "short"
        }!.rect
        precondition(
            dual.displayList.hits.contains {
                $0.action == .select && $0.value == "tail17" && $0.rect.y >= shortViewport.y
                    && $0.rect.y + $0.rect.height <= shortViewport.y + shortViewport.height
            }, "Keyboard reveal must keep the last row visible in the shorter navigator")
        try export("workspace-resources-two-navigators-light", dual.displayList)
        await settings.flush()
        await engine.shutdown()
        print(
            "Resource-list native checks passed: toolbar-free rows, expansion spring, pointer selection, filtering and recovery, inspector scrolling/location/reset, collapse and keyboard reveal in the shorter navigator"
        )
    }
}
