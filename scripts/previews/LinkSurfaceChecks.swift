import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingRender
import StingRuntime
import StingProviders

@MainActor private final class LinkFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Link destinations are captured at the actual adapter boundary. No browser,
/// mail app, clipboard or provider is used by this native interaction fixture.
@MainActor enum LinkSurfaceChecks {
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-links-" + UUID().uuidString)
        let domain = "run.lambda.sting.links." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let shared = "https://example.invalid/shared",
            replaced = "https://example.invalid/replaced", mail = "mailto:support@example.invalid"
        let label =
            "Read the complete reference with café 👩🏽‍💻, practical examples and every important detail"
        let text =
            "## Reference links\n\n[\(label)](\(shared))\n\n```swift\nlet value = 42\n```\n\n[Second reference](\(shared))\n\n[Support](\(mail))"
        let nodes = [
            ResourceNode(id: "links", title: "Reference links", content: .note(body: text)),
            ResourceNode(
                id: "other", title: "Other document",
                content: .note(body: "[Unrelated](https://example.invalid/other)")),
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
                condition, failure: WorkspaceError.invalid("Link fixture did not reach its state at line \(line)"))
        }
        try await wait { store.receivedFirstSnapshot }
        store.showSidebar = false
        store.showInspector = false
        store.selectedID = "links"
        var pane = Pane(id: "links-pane")
        pane.open("links")
        var opened: [String] = [], copied: [String] = []
        let view = try MetalWorkspaceView(
            store: store, initialPanes: .leaf(pane), copyText: { copied.append($0) },
            openLink: { opened.append($0.absoluteString) })
        let window = LinkFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 720), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 360, height: 720)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        defer { window.close() }
        func frame() -> DisplayList {
            view.draw()
            return view.displayList
        }
        func key(_ code: UInt16, _ characters: String, shift: Bool = false) {
            view.keyDown(
                with: NativeCheckSupport.key(code, windowNumber: window.windowNumber,
                characters: characters, ignoringModifiers: characters,
                modifiers: shift ? .shift : []))
        }
        func focused(_ hit: HitRegion, in list: DisplayList) -> Bool {
            let inset = UIDocumentControls.isLink(hit) ? -2.0 : -3
            var bounds = hit.rect
            if UIDocumentControls.isLink(hit) {
                let pieces = list.hits.filter {
                    $0.action == .openLink && $0.keyboardID == hit.keyboardID
                }
                let left = pieces.map(\.rect.x).min()!, top = pieces.map(\.rect.y).min()!
                let right = pieces.map { $0.rect.x + $0.rect.width }.max()!,
                    bottom = pieces.map { $0.rect.y + $0.rect.height }.max()!
                bounds = Rect(left, top, right - left, bottom - top)
            }
            return list.commands.contains {
                if case .roundedStroke(let rect, _, 2, let ink) = $0 {
                    rect == bounds.inset(inset) && ink.role == .accent
                } else {
                    false
                }
            }
        }
        try await wait {
            UIDocumentControls.navigation(frame().hits.filter(UIDocumentControls.isNavigable)).count
                == 4
        }
        let actions = UIDocumentControls.navigation(
            frame().hits.filter(UIDocumentControls.isNavigable))
        precondition(actions.map(\.action) == [.openLink, .copyText, .openLink, .openLink])
        let parts = frame().hits.filter { $0.keyboardID == actions[0].keyboardID }
        precondition(parts.count > 1)
        let ax = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
            .filter { $0.accessibilityRole() == .link }
        precondition(
            ax.count == 3,
            "A wrapped link is one accessible link; a repeated destination remains separately reachable"
        )
        let retained = ax.first { $0.accessibilityLabel() == label }!
        precondition((retained.accessibilityValue() as? String) == shared)
        let left = parts.map(\.rect.x).min()!, top = parts.map(\.rect.y).min()!
        let right = parts.map { $0.rect.x + $0.rect.width }.max()!,
            bottom = parts.map { $0.rect.y + $0.rect.height }.max()!
        let bounds = window.convertToScreen(
            view.convert(
                NSRect(x: left, y: top, width: right - left, height: bottom - top), to: nil))
        precondition(retained.accessibilityFrame() == bounds)
        key(48, "\t")
        precondition(parts.allSatisfy { focused($0, in: frame()) })
        key(36, "\r")
        precondition(opened == [shared])
        key(48, "\t")
        precondition(focused(actions[1], in: frame()))
        key(36, "\r")
        precondition(copied == ["let value = 42\n"])
        key(48, "\t")
        precondition(focused(actions[2], in: frame()))
        key(49, " ")
        precondition(opened == [shared, shared])
        key(48, "\t", shift: true)
        precondition(focused(actions[1], in: frame()))
        key(48, "\t", shift: true)
        precondition(focused(actions[0], in: frame()))
        key(48, "\t")
        key(48, "\t")
        key(48, "\t")
        key(36, "\r")
        precondition(opened.last == mail && opened.count == 3)
        let last = parts.last!
        view.mouseDown(
            with: NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: view.convert(NSPoint(x: last.rect.x + 2, y: last.rect.y + 5), to: nil),
                modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)!)
        precondition(opened.count == 4 && opened.last == shared)
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        _ = frame()
        precondition(opened.count == 5 && opened.last == shared)
        key(53, "\u{1b}")
        key(48, "\t")
        for theme in [ColorTheme.light, .sting] {
            try PreviewSurfaces.export(
                frame(), from: view, name: "links-wrapped-focused-\(theme.rawValue)", theme: theme,
                device: device, output: output)
        }
        window.setContentSize(NSSize(width: 1000, height: 720))
        view.frame.size = NSSize(width: 1000, height: 720)
        for _ in 0..<22 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        let wide = UIDocumentControls.navigation(frame().hits.filter(UIDocumentControls.isLink))
        precondition(wide[0].keyboardID == actions[0].keyboardID && focused(wide[0], in: frame()))
        let current = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityRole() == .link && $0.accessibilityLabel() == label }!
        precondition(
            current === retained,
            "Resize preserves the native accessibility element for the logical link")
        try PreviewSurfaces.export(
            frame(), from: view, name: "links-wide-focused-light", theme: .light, device: device,
            output: output)
        let document = try await engine.openDocument("links")!
        _ = try await engine.saveDocument(
            document, text: text.replacingOccurrences(of: shared, with: replaced))
        try await wait { store.snapshot.node("links")?.content.text.contains(replaced) == true }
        _ = frame()
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        _ = frame()
        precondition(
            opened.count == 5, "A retained link cannot open its previous destination after an edit")
        precondition(store.onPresentResource?("other", .markdown) == true)
        _ = frame()
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        _ = frame()
        precondition(opened.count == 5, "A replaced document rejects old link actions")
        var detachedOpened: [String] = []
        let detached = try ResourceWindowController(
            store: store, id: "links", copyText: { copied.append($0) },
            openLink: { detachedOpened.append($0.absoluteString) })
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
        detachedKey(48, "\t")
        detachedKey(36, "\r")
        detachedKey(48, "\t")
        detachedKey(48, "\t")
        detachedKey(36, "\r")
        precondition(detachedOpened == [replaced, replaced] && copied.count == 1)
        detached.surface.draw()
        let closed = (detached.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityRole() == .link }!
        detached.close()
        precondition(closed.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(detachedOpened.count == 2 && detached.window?.isVisible == false)
        let adapter = ChatContentActions(openLink: { opened.append($0.absoluteString) })
        let forged = HitRegion(Rect(0, 0, 100, 30), .openLink, "javascript:alert(1)")
        var invalid = DisplayList(width: 300, height: 200)
        invalid.hits = [forged]
        precondition(adapter.perform(forged, in: view, frame: invalid) && opened.count == 5)
        adapter.close()
        precondition(adapter.perform(actions[0], in: view, frame: frame()) && opened.count == 5)
        window.close()
        store.selectedID = "links"
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(opened.count == 5 && !window.isVisible && store.selectedID == "links")
        await settings.flush()
        await engine.shutdown()
        print(
            "Link native checks passed: wrapped logical focus/AX roles and frames, repeated destinations, reading order, Tab/Shift-Tab/Return/Space, pointer/AX dispatch, resize identity, edited/replaced/closed rejection, detached navigation and captured destinations"
        )
    }
}
