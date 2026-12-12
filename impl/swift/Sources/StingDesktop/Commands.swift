import StingAppKit
import AppKit
import StingProtocol
import StingRender

struct AppAction: Identifiable {
    let id: CommandID
    let title: String
    let symbol: String
    let key: String
    let modifiers: NSEvent.ModifierFlags
    var aliasFor: CommandID?
    var sequenceLabel: String?
    var keyEquivalent: String {
        switch NamedKey(rawValue: key) {
        case .left: "\u{f702}"
        case .right: "\u{f703}"
        case .up: "\u{f700}"
        case .down: "\u{f701}"
        case .backspace: "\u{8}"
        case .plus: "+"
        default: key
        }
    }
    var shortcut: String {
        if let sequenceLabel { return sequenceLabel }
        let label: String
        switch NamedKey(rawValue: key) {
        case .plus: label = "+"
        case .backspace: label = "⌫"
        default: label = key.uppercased()
        }
        return (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "")
            + label
    }
}

/// One declaration drives the command palette, native menu, toolbar labels and shortcuts.
@MainActor
enum DesktopCommands {
    static var registry = try! CommandRegistry(definitions: CommandRegistry.catalog)
    static var all: [AppAction] {
        registry.definitions.filter { $0.scope == .global || $0.scope == .normal }.map {
            definition in
            let binding = registry.binding(for: definition.id) ?? ""
            let chords = binding.split(separator: " ")
            let parts = chords.count <= 1 ? binding.split(separator: "+").map(String.init) : []
            var modifiers: NSEvent.ModifierFlags = []
            for modifier in parts.dropLast().compactMap(KeyModifier.init(rawValue:)) {
                switch modifier {
                case .command: modifiers.insert(.command)
                case .control: modifiers.insert(.control)
                case .option: modifiers.insert(.option)
                case .shift: modifiers.insert(.shift)
                }
            }
            let icons: [CommandID: String] = [
                .palette: "command", .conversation: "bubble.left.and.bubble.right",
                .folder: "folder.badge.plus", .`import`: "square.and.arrow.down",
                .split: "rectangle.split.2x1", .splitDown: "rectangle.split.1x2",
                .nestPane: "rectangle.inset.filled", .ungroupPane: "rectangle.on.rectangle.slash",
                .splitOutside: "rectangle.split.2x1",
                .splitOutsideDown: "rectangle.split.1x2",
                .closePane: "xmark", .window: "macwindow.badge.plus", .inspector: "sidebar.right",
                .rename: "pencil", .cancel: "stop.circle", .focus: "text.cursor",
                .directory: "folder", .terminal: "terminal", .proxies: "network",
                .keymap: "keyboard",
            ]
            return AppAction(
                id: definition.id, title: definition.title,
                symbol: icons[definition.id] ?? "keyboard", key: parts.last ?? "",
                modifiers: modifiers, aliasFor: definition.aliasFor,
                sequenceLabel: chords.count > 1 ? binding : nil)
        }
    }
    static func action(_ id: CommandID) -> AppAction { all.first { $0.id == id }! }
}

@MainActor
final class MenuRouter: NSObject, NSMenuItemValidation, NSMenuDelegate {
    weak var store: WorkspaceStore?
    var onConnectPhone: (() -> Void)?
    var onOpenMeetingTranscript: (() -> Void)?
    var onStartMeeting: (() -> Void)?
    @objc private func startMeeting() { onStartMeeting?() }
    @objc private func openMeetingTranscript() { onOpenMeetingTranscript?() }
    private weak var fpsSelector: NSSegmentedControl?
    @objc private func chooseFPSMode(_ sender: NSSegmentedControl) {
        guard FPSMode.allCases.indices.contains(sender.selectedSegment) else { return }
        DesktopAppearance.shared.update { $0.fpsMode = FPSMode.allCases[sender.selectedSegment] }
    }
    @objc private func syncFPSSelector() {
        fpsSelector?.selectedSegment = FPSMode.allCases.firstIndex(of: DesktopAppearance.shared.value.fpsMode) ?? -1
    }

    @objc private func toggleFPSCounter() {
        DesktopAppearance.shared.update { $0.showsWindowFPS = !$0.displaysFPS }
    }
    @objc private func connectPhone() { onConnectPhone?() }
    @objc private func openRecentFolder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        store?.openFolder(URL(fileURLWithPath: path))
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for path in store?.settings.value.workspaceFolders.paths ?? [] {
            let item = NSMenuItem(
                title: path, action: #selector(openRecentFolder(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = path
            menu.addItem(item)
        }
        if menu.items.isEmpty {
            let empty = NSMenuItem(title: "No Recent Folders", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
    }
    @objc func invoke(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? CommandID else { return }
        guard FocusManager.allows(id) else { return }
        store?.perform(id, in: NSApp.keyWindow)
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleFPSCounter) {
            item.state = DesktopAppearance.shared.value.displaysFPS ? .on : .off
            return true
        }
        guard let id = item.representedObject as? CommandID else { return true }
        return FocusManager.allows(id)
    }
    private var bufferShortcutMonitor: Any?
    func install(store: WorkspaceStore) {
        self.store = store
        // Control-N can otherwise reach NSTextView as moveDown:, or have no window responder.
        if bufferShortcutMonitor == nil {
            bufferShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.modifierFlags.contains(.control), !event.modifierFlags.contains(.command),
                    let store = self?.store else { return event }
                let chord = WorkspaceKey.chord(for: event, key: WorkspaceKey.name(for: event))
                guard let action = store.commandRegistry.resolve(chord, scope: .global),
                    action == .newBuffer || action == .newWindow else { return event }
                if !event.isARepeat { store.perform(action, in: event.window) }
                return nil
            }
        }
        let menu = NSMenu()
        let appItem = NSMenuItem()
        menu.addItem(appItem)
        let app = NSMenu()
        appItem.submenu = app
        app.addItem(
            withTitle: "About Sting",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(
            withTitle: "Hide Sting", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(
            withTitle: "Quit Sting", action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        let workspaceItem = NSMenuItem(title: "Workspace", action: nil, keyEquivalent: "")
        menu.addItem(workspaceItem)
        let workspace = NSMenu(title: "Workspace")
        workspaceItem.submenu = workspace
        for action in DesktopCommands.all
        where store.commandRegistry.definitions.first(where: { $0.id == action.id })?.scope
            == .global
        {
            if action.id == .resetLayout || PaneFocusCommand(rawValue: action.id.rawValue) != nil {
                continue
            }
            let item = NSMenuItem(
                title: action.title, action: #selector(invoke(_:)),
                keyEquivalent: action.keyEquivalent)
            item.keyEquivalentModifierMask = action.modifiers
            item.isHidden = action.aliasFor != nil
            item.allowsKeyEquivalentWhenHidden = true
            item.target = self
            item.representedObject = action.id
            workspace.addItem(item)
        }
        let recent = NSMenuItem(title: "Recent Folders", action: nil, keyEquivalent: "")
        recent.submenu = NSMenu(title: "Recent Folders")
        recent.submenu?.delegate = self
        workspace.addItem(recent)
        workspace.addItem(.separator())
        let phone = NSMenuItem(
            title: "Connect iPhone…", action: #selector(connectPhone), keyEquivalent: "")
        phone.target = self
        workspace.addItem(phone)
        let recordMeeting = NSMenuItem(title: "Start Meeting", action: #selector(startMeeting), keyEquivalent: "")
        recordMeeting.target = self
        workspace.addItem(recordMeeting)
        let meeting = NSMenuItem(title: "Meetings…",
                                 action: #selector(openMeetingTranscript), keyEquivalent: "")
        meeting.target = self
        workspace.addItem(meeting)
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        menu.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        editItem.submenu = edit
        for (title, selector, key) in [
            ("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
            ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
        ] {
            edit.addItem(
                withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let redo = NSMenuItem(title: "Redo", action: NSSelectorFromString("redo:"), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.insertItem(redo, at: 1)
        let viewItem = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
        menu.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        viewItem.submenu = viewMenu
        for view in BuiltinWorkspaceView.allCases {
            let item = NSMenuItem(
                title: view.title, action: #selector(MetalWorkspaceView.openWorkspaceView(_:)),
                keyEquivalent: "")
            item.representedObject = view.rawValue
            viewMenu.addItem(item)
        }
        viewMenu.addItem(.separator())
        for action in DesktopCommands.all
        where [.resetLayout, .nestPane, .ungroupPane, .splitOutside, .splitOutsideDown].contains(action.id)
            || PaneFocusCommand(rawValue: action.id.rawValue) != nil {
            let item = NSMenuItem(
                title: action.title, action: #selector(invoke(_:)),
                keyEquivalent: action.keyEquivalent)
            item.keyEquivalentModifierMask = action.modifiers
            item.target = self
            item.representedObject = action.id
            viewMenu.addItem(item)
        }
        viewMenu.addItem(.separator())
        let fps = NSMenuItem(
            title: "Show FPS Counters", action: #selector(toggleFPSCounter), keyEquivalent: "")
        fps.target = self
        viewMenu.addItem(fps)
        let selector = NSSegmentedControl(labels: FPSMode.allCases.map(\.title),
            trackingMode: .selectOne, target: self, action: #selector(chooseFPSMode(_:)))
        selector.segmentStyle = .rounded
        selector.setAccessibilityLabel("FPS display")
        selector.sizeToFit()
        let row = NSView(frame: selector.frame.insetBy(dx: -12, dy: -4))
        selector.setFrameOrigin(NSPoint(x: 12, y: 4))
        row.addSubview(selector)
        let fpsModeItem = NSMenuItem()
        fpsModeItem.view = row
        viewMenu.addItem(fpsModeItem)
        fpsSelector = selector
        syncFPSSelector()
        NotificationCenter.default.addObserver(self, selector: #selector(syncFPSSelector),
            name: DesktopAppearance.changed, object: nil)
        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        menu.addItem(windowItem)
        let window = NSMenu(title: "Window")
        windowItem.submenu = window
        window.addItem(
            withTitle: "Minimize", action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m")
        window.addItem(
            withTitle: "Maximize / Restore", action: #selector(NSWindow.zoom(_:)), keyEquivalent: ""
        )
        NSApp.windowsMenu = window
        NSApp.mainMenu = menu
    }
}
