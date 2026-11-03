import AppKit
import StingProtocol

struct AppAction: Identifiable {
    let id: CommandID
    let title: String
    let symbol: String
    let key: String
    let modifiers: NSEvent.ModifierFlags
    var aliasFor:CommandID?
    var keyEquivalent:String {
        switch NamedKey(rawValue:key) {
        case .left:"\u{f702}"
        case .right:"\u{f703}"
        case .up:"\u{f700}"
        case .down:"\u{f701}"
        case .backspace:"\u{8}"
        default:key
        }
    }
    var shortcut: String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "") +
        (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "") + (NamedKey(rawValue:key) == .backspace ? "⌫":key.uppercased())
    }
}

/// One declaration drives the command palette, native menu, toolbar labels and shortcuts.
@MainActor
enum DesktopCommands {
    static var registry = try! CommandRegistry(definitions: CommandRegistry.catalog)
    static var all: [AppAction] {
        registry.definitions.filter { $0.scope == .global || $0.scope == .normal }.map { definition in
            let parts = (registry.binding(for: definition.id) ?? "").split(separator: "+").map(String.init)
            var modifiers: NSEvent.ModifierFlags = []
            for modifier in parts.dropLast().compactMap(KeyModifier.init(rawValue:)) {
                switch modifier {
                case .command:modifiers.insert(.command)
                case .control:modifiers.insert(.control)
                case .option:modifiers.insert(.option)
                case .shift:modifiers.insert(.shift)
                }
            }
            let icons:[CommandID:String] = [.palette:"command", .conversation:"bubble.left.and.bubble.right", .folder:"folder.badge.plus", .`import`:"square.and.arrow.down", .split:"rectangle.split.2x1", .splitDown:"rectangle.split.1x2", .closePane:"xmark", .window:"macwindow.badge.plus", .inspector:"sidebar.right", .rename:"pencil", .cancel:"stop.circle", .focus:"text.cursor", .directory:"folder", .proxies:"network", .keymap:"keyboard"]
            return AppAction(id: definition.id, title: definition.title, symbol: icons[definition.id] ?? "keyboard", key: parts.last ?? "", modifiers: modifiers,aliasFor:definition.aliasFor)
        }
    }
    static func action(_ id: CommandID) -> AppAction { all.first { $0.id == id }! }
}

@MainActor
final class MenuRouter: NSObject,NSMenuItemValidation {
    weak var store: WorkspaceStore?
    @objc func invoke(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? CommandID else { return }
        guard FocusManager.allows(id) else { return }
        store?.perform(id)
    }
    func validateMenuItem(_ item:NSMenuItem)->Bool {
        guard let id=item.representedObject as? CommandID else { return true }
        return FocusManager.allows(id)
    }
    func install(store: WorkspaceStore) {
        self.store = store
        let menu = NSMenu()
        let appItem = NSMenuItem(); menu.addItem(appItem)
        let app = NSMenu(); appItem.submenu = app
        app.addItem(withTitle: "About Sting", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Sting", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Sting", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let workspaceItem = NSMenuItem(title: "Workspace", action: nil, keyEquivalent: ""); menu.addItem(workspaceItem)
        let workspace = NSMenu(title: "Workspace"); workspaceItem.submenu = workspace
        for action in DesktopCommands.all where store.commandRegistry.definitions.first(where: { $0.id == action.id })?.scope == .global {
            let item = NSMenuItem(title: action.title, action: #selector(invoke(_:)), keyEquivalent: action.keyEquivalent)
            item.keyEquivalentModifierMask = action.modifiers
            item.isHidden=action.aliasFor != nil
            item.allowsKeyEquivalentWhenHidden=true
            item.target = self; item.representedObject = action.id; workspace.addItem(item)
        }
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: ""); menu.addItem(editItem)
        let edit = NSMenu(title: "Edit"); editItem.submenu = edit
        for (title, selector, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: ""); menu.addItem(windowItem)
        let window = NSMenu(title: "Window"); windowItem.submenu = window
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle:"Maximize / Restore",action:#selector(NSWindow.zoom(_:)),keyEquivalent:"")
        NSApp.windowsMenu = window
        NSApp.mainMenu = menu
    }
}
