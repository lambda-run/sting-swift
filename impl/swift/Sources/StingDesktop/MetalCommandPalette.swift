import StingAppKit
import AppKit
import StingRender

@MainActor
final class MetalCommandPalette: SurfaceWindowController, NSTextFieldDelegate {
    private let store: WorkspaceStore
    private let showSetting: (SettingID) -> Void
    private let field = NSTextField()
    private enum Entry {
        case command(AppAction)
        case setting(AnySettingDefinition)
        var title: String {
            switch self {
            case .command(let action): action.title
            case .setting(let definition): definition.group.title + ": " + definition.title
            }
        }
        var identity: String {
            switch self {
            case .command(let action): "command:" + action.id.rawValue
            case .setting(let definition): "setting:" + definition.id.rawValue
            }
        }
        var keywords: [String] {
            switch self {
            case .command(let action): [action.id.rawValue]
            case .setting(let definition): [definition.id.rawValue] + definition.searchAliases
            }
        }
    }
    private var selected = 0
    private weak var commandWindow: NSWindow?
    private var wheelRemainder = 0.0
    private var cachedQuery: String?
    private var cachedEntries: [Entry] = []
    private var entries: [Entry] {
        let query = SearchQuery(field.stringValue)
        if cachedQuery == query.text { return cachedEntries }
        let commands = DesktopCommands.all.filter { $0.aliasFor == nil && $0.id != .palette }.map(
            Entry.command)
        let settings = query.isEmpty ? [] : GeneralSettings.definitions.map(Entry.setting)
        cachedEntries = (settings + commands).enumerated().compactMap {
            index, entry -> (Int, Int, Entry)? in
            query.score(title: entry.title, keywords: entry.keywords).map { ($0, index, entry) }
        }.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }.map { $0.2 }
        cachedQuery = query.text
        return cachedEntries
    }
    init(store: WorkspaceStore, showSetting: @escaping (SettingID) -> Void) throws {
        self.store = store
        self.showSetting = showSetting
        try super.init(title: "Commands", width: 570, height: CommandPaletteLayout.defaultHeight,
                       showsHeader: false)
        window?.identifier = .stingCommands
        surface.headerDragHeight = CommandPaletteLayout.searchTop
        textInput(field, placeholder: "Find a command…")
        field.delegate = self
        field.setAccessibilityLabel("Search commands and settings")
        surface.pixelScrollAction = { [weak self] pixels in self?.scroll(pixels) }
        surface.hoverAction = { [weak self] hit in
            guard let self, hit?.action == .run, let value = hit?.value, let index = Int(value)
            else { return }
            self.selected = index
            self.invalidate()
        }
        store.settings.observe(self) { [weak self] in
            guard let self else { return }
            let current = self.entries
            let identity =
                current.indices.contains(self.selected) ? current[self.selected].identity : nil
            self.cachedQuery = nil
            let updated = self.entries
            self.selected =
                updated.firstIndex(where: { $0.identity == identity })
                ?? min(self.selected, max(0, updated.count - 1))
            self.invalidate()
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func showWindow(_ sender: Any?) {
        guard let window else { return }
        if !window.isVisible {
            commandWindow = NSApp.keyWindow ?? NSApp.mainWindow
            field.abortEditing()
            field.stringValue = ""
            selected = 0
            wheelRemainder = 0
            super.showWindow(sender)
        } else if window.alphaValue > 0 && !window.isKeyWindow {
            window.makeKeyAndOrderFront(sender)
        }
        if field.currentEditor() == nil { window.makeFirstResponder(field) }
    }
    func controlTextDidChange(_ obj: Notification) {
        selected = 0
        wheelRemainder = 0
        invalidate()
    }
    func controlTextDidBeginEditing(_ obj: Notification) { invalidate() }
    func controlTextDidEndEditing(_ obj: Notification) { invalidate() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool
    {
        if command == #selector(NSResponder.moveDown(_:)) {
            selected = min(max(0, entries.count - 1), selected + 1)
            invalidate()
            return true
        }
        if command == #selector(NSResponder.moveUp(_:)) {
            selected = max(0, selected - 1)
            invalidate()
            return true
        }
        if command == #selector(NSResponder.insertNewline(_:)) {
            runSelected()
            return true
        }
        if command == #selector(NSResponder.cancelOperation(_:)) {
            close()
            return true
        }
        return false
    }
    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        let inset = SurfaceChrome.contentInset
        let entries = self.entries
        let layout = CommandPaletteLayout(
            width: width, height: height, count: entries.count, selected: selected)
        let clearState: UIControls.State =
            surface.pressedHit?.value == "search"
            ? .pressed : (surface.hoveredHit?.value == "search" ? .hovered : .normal)
        let editor = UIControls.search(
            in: layout.search, hasQuery: !field.stringValue.isEmpty,
            focused: field.currentEditor() != nil
                && window?.firstResponder === field.currentEditor(), clearState: clearState,
            into: &list)
        field.frame = NSRect(x: editor.x, y: editor.y, width: editor.width, height: editor.height)
        if !entries.isEmpty {
            let selectedRow = layout.row(layout.selected)
            let y = motion.value(selectedRow.y, for: "palette.selection")
            list.commands.append(.clip(layout.results))
            list.commands.append(
                .rounded(Rect(selectedRow.x, y, selectedRow.width, selectedRow.height), 7, .raised))
            list.commands.append(.unclip)
        }
        for i in layout.visibleRange {
            let entry = entries[i], rect = layout.row(i), y = rect.y
            list.text(entry.title, inset, y + 10, width - 210, size: 12)
            switch entry {
            case .command(let action):
                if let state = store.commandState(action.id) {
                    list.text(state, width - 172, y + 11, 64, size: 10, ink: .accent)
                }
                list.commands.append(
                    .rightText(Rect(width - 100, y + 10, 76, 20), action.shortcut, 11, .muted, true)
                )
            case .setting(let definition):
                list.commands.append(
                    .rightText(
                        Rect(width - 172, y + 11, 148, 20),
                        definition.label(in: store.settings.value), 10, .muted, false))
            }
            list.hits.append(
                HitRegion(
                    rect, .run, String(i),
                    accessibility: .init(label: entry.title + (i == selected ? ", selected" : ""))))
        }
        if entries.isEmpty {
            let top = layout.results.y + 48
            list.commands.append(
                .centerText(
                    Rect(inset, top, width - 2 * inset, 28), "No matching commands", 14, .text,
                    false))
            list.commands.append(
                .centerText(
                    Rect(inset, top + 32, width - 2 * inset, 24),
                    "Try a different command or setting name.", 12, .muted, false))
        }
        list.commands.append(.line(inset, height - 40, width - inset, height - 40, 0.75, .line))
        list.text(
            "↑ ↓ navigate     ↵ run     esc close", inset, height - 27, width - 2 * inset - 120,
            size: 10, ink: .muted)
        list.commands.append(
            .rightText(
                Rect(width - inset - 110, height - 27, 110, 20),
                "\(entries.count) " + (entries.count == 1 ? "result" : "results"), 10, .muted, false
            ))
    }
    override func scroll(_ delta: Double) {
        guard delta.isFinite, delta != 0, !entries.isEmpty else { return }
        let limit = Double(entries.count) * CommandPaletteLayout.rowHeight
        wheelRemainder = min(limit, max(-limit, wheelRemainder + delta))
        let steps = Int(wheelRemainder / CommandPaletteLayout.rowHeight)
        guard steps != 0 else { return }
        wheelRemainder -= Double(steps) * CommandPaletteLayout.rowHeight
        selected = min(entries.count - 1, max(0, selected + steps))
        if selected == 0 || selected == entries.count - 1 { wheelRemainder = 0 }
        invalidate()
    }
    override func handle(_ hit: HitRegion) {
        if hit.action == .reset, hit.value == "search" {
            field.stringValue = ""
            selected = 0
            wheelRemainder = 0
            window?.makeFirstResponder(field)
            invalidate()
            return
        }
        if hit.action == .run, let i = Int(hit.value) {
            selected = i
            runSelected()
        }
    }
    private func runSelected() {
        guard entries.indices.contains(selected) else { return }
        let entry = entries[selected]
        let targetWindow = commandWindow
        close()
        switch entry {
        case .command(let action): store.perform(action.id, in: targetWindow)
        case .setting(let definition): showSetting(definition.id)
        }
    }
}
