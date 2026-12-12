import OneShotUIAppKit
import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

@MainActor private final class OpenViewsFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor enum OpenViewsSurfaceChecks {
    private static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Open Views fixture did not reach its expected state")
    }
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-open-views-" + UUID().uuidString)
        let domain = "run.lambda.sting.open-views." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let notes = (0..<40).map {
            ResourceNode(
                id: "n\($0)", parentID: "root",
                title: $0 == 2 ? "Café launch review" : "Document \($0)",
                content: .note(body: "Review the open-view component."))
        }
        let nodes =
            [ResourceNode(id: "root", title: "Review workspace", content: .workspace)] + notes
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
        store.showInspector = false
        store.selectedID = "n0"
        var browser = Pane(id: "browser", content: .tree)
        browser.navigationMode = .openViews
        var files = Pane(id: "files")
        for note in notes { files.open(note.id) }
        let view = try MetalWorkspaceView(
            store: store, initialPanes: .split(.horizontal, 0.4, .leaf(browser), .leaf(files)))
        let window = OpenViewsFixtureWindow(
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
            let element = elements.first { $0.accessibilityLabel() == hit.accessibility.label }!
            precondition(element.accessibilityPerformPress())
            try await Task.sleep(for: .milliseconds(20))
            _ = frame()
        }
        func export(_ name: String, theme: ColorTheme = .light) throws {
            let list = frame()
            for field in view.subviews.compactMap({ $0 as? NSTextField }) {
                let ink = theme.resolve(.text)
                field.textColor = NSColor(calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: 1)
            }
            try PreviewSurfaces.export(
                list, from: view, name: name, theme: theme, device: device, output: output)
        }
        _ = frame()
        let search = view.subviews.compactMap { $0 as? NSTextField }.first {
            $0.accessibilityLabel() == "Find open views"
        }!
        let input = search.delegate as! NativeTextInput
        func listTabs() -> [HitRegion] {
            let list = frame(),
                pane = list.hits.first { $0.action == .focusPane && $0.value == "browser" }!.rect
            return list.hits.filter {
                $0.action == .tabSelect && $0.rect.x < pane.x + pane.width
                    && $0.rect.y >= search.frame.maxY
            }
        }
        let fixedY = search.frame.minY, selection = store.selectedID
        key(125, "\u{f701}")
        _ = frame()
        precondition(
            store.selectedID == selection && !search.isHidden,
            "Arrows must highlight a view without opening a utility tab")
        precondition(
            frame().commands.contains {
                if case .roundedStroke(_, _, 1.5, let ink) = $0 { return ink.role == .accent }
                return false
            })
        key(119, "\u{f72b}")
        let finalTab = PaneControlTarget("files", files.tabs.last!.id).encoded
        precondition(
            listTabs().contains { $0.value == finalTab }, "End must reveal the final open view")
        precondition(
            search.frame.minY == fixedY, "Scrolling rows must not move their native search editor")
        key(115, "\u{f729}")
        window.makeFirstResponder(search)
        precondition(
            search.currentEditor() != nil, "The native search must own a real field editor")
        func query(_ text: String) {
            search.stringValue = text
            input.controlTextDidChange(
                Notification(name: NSControl.textDidChangeNotification, object: search))
            _ = frame()
        }
        query("review cafe")
        let filtered = listTabs().filter { PaneControlTarget.decode($0.value)?.paneID == "files" }
        precondition(
            filtered.count == 1
                && PaneControlTarget.decode(filtered[0].value)?.itemID == files.tabs[2].id)
        precondition(store.selectedID == selection)
        if let editor = search.currentEditor() as? NSTextView {
            editor.setSelectedRange(NSRange(location: 2, length: 3))
            _ = frame()
            _ = frame()
            precondition(
                editor.selectedRange() == NSRange(location: 2, length: 3),
                "Unchanged queries must preserve native text selection across frames")
        }
        try export("open-views-filtered-light")
        try export("open-views-filtered-sting", theme: .sting)
        precondition(
            input.control(
                search, textView: NSTextView(),
                doCommandBy: #selector(NSResponder.insertNewline(_:))))
        _ = frame()
        precondition(store.selectedID == "n2", "Return must open the highlighted original tab")
        precondition(
            frame().hits.contains {
                $0.action == .focusPane && $0.value == "files"
                    && $0.accessibility.label?.contains("active") == true
            })
        let clear = frame().hits.first { $0.action == .openViewsClear }!
        try await press(clear)
        precondition(search.stringValue.isEmpty && search.currentEditor() != nil)
        query("no-such-open-view")
        precondition(!listTabs().contains { PaneControlTarget.decode($0.value)?.paneID == "files" })
        try export("open-views-empty-light")
        let recovery = frame().hits.last { $0.action == .openViewsClear }!
        precondition(
            frame().hit(x: recovery.rect.x + 2, y: recovery.rect.y + 2)?.action == .openViewsClear)
        try await press(recovery)
        precondition(search.stringValue.isEmpty)
        query("日本語 [a.b]")
        precondition(search.stringValue == "日本語 [a.b]")
        precondition(
            input.control(
                search, textView: NSTextView(),
                doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        precondition(search.stringValue.isEmpty)
        precondition(
            input.control(
                search, textView: NSTextView(),
                doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        precondition(window.firstResponder === view)
        key(119, "\u{f72b}")
        _ = frame()
        try export("open-views-last-row-light")
        view.frame.size = NSSize(width: 600, height: 520)
        window.setContentSize(view.frame.size)
        _ = frame()
        for _ in 0..<24 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        precondition(!search.isHidden)
        try export("open-views-narrow-light")
        window.orderOut(nil)

        // Multiple existing resource panes must keep the Browse action's owner.
        store.selectedID = nil
        let panes = PaneTree.split(
            .horizontal, 0.35, .leaf(Pane(id: "existing", resourceID: "n0")),
            .split(
                .horizontal, 0.5, .leaf(Pane(id: "empty")), .leaf(Pane(id: "tree", content: .tree)))
        )
        let recoveryView = try MetalWorkspaceView(store: store, initialPanes: panes)
        let recoveryWindow = OpenViewsFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720), styleMask: [.borderless],
            backing: .buffered, defer: false)
        recoveryWindow.isReleasedWhenClosed = false
        recoveryWindow.contentView = recoveryView
        recoveryView.frame = NSRect(x: 0, y: 0, width: 1100, height: 720)
        defer { recoveryWindow.close() }
        recoveryWindow.makeKeyAndOrderFront(nil)
        recoveryView.draw()
        let browse = recoveryView.displayList.hits.first {
            $0.action == .browseResources && $0.value == "empty"
        }!
        let elements = (recoveryView.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        precondition(
            elements.first { $0.accessibilityLabel() == browse.accessibility.label }!
                .accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        recoveryView.draw()
        let resource = recoveryView.displayList.hits.first {
            $0.action == .select && $0.value == "n3"
        }!
        let resourceElements = (recoveryView.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        precondition(
            resourceElements.first { $0.accessibilityLabel() == resource.accessibility.label }!
                .accessibilityPerformPress())
        try await wait {
            recoveryView.draw()
            return recoveryView.displayList.hits.contains {
                $0.action == .tabSelect && PaneControlTarget.decode($0.value)?.paneID == "empty"
                    && $0.accessibility.label?.contains("Document 3") == true
            }
        }
        precondition(
            recoveryView.displayList.hits.contains {
                $0.action == .tabSelect && PaneControlTarget.decode($0.value)?.paneID == "existing"
                    && $0.accessibility.label?.contains("Document 0") == true
            })
        try PreviewSurfaces.export(
            recoveryView.displayList, from: recoveryView, name: "empty-pane-recovery-light",
            theme: .light, device: device, output: output)
        recoveryWindow.close()
        await settings.flush()
        await engine.shutdown()
        print(
            "Open Views native checks passed: highlight without activation, End reveal, fixed native search, literal accent/Unicode filtering, caret preservation, Return activation, empty recovery, Escape focus, narrow layout and correct empty-pane Browse ownership"
        )
    }
}
