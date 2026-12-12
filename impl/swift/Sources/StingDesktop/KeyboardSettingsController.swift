import StingAppKit
import AppKit
import StingProtocol
import StingRender

private extension TaskVMProvider {
    var website: String {
        switch self {
        case .freestyle: "freestyle.sh"
        case .boat: "boat.dev"
        }
    }

    var keyInstructions: URL {
        switch self {
        case .freestyle: URL(string: "https://www.freestyle.sh/docs/quickstart")!
        case .boat: URL(string: "https://docs.boat.dev/api/v1#authentication")!
        }
    }
}

@MainActor
final class KeyboardSettingsController: SurfaceWindowController, NSTextFieldDelegate {
    private enum Section { case general, keyboard, connections }
    private enum ConnectionCategory: String, CaseIterable {
        case models, vm, ssh, devices

        var title: String {
            switch self {
            case .models: "Model Accounts"
            case .vm: "VM Providers"
            case .ssh: "SSH Hosts"
            case .devices: "Devices"
            }
        }
    }
    private enum Category: Equatable {
        case allSettings
        case group(SettingGroup)
        case connection(ConnectionCategory)
        case keyboard

        var id: String {
            switch self {
            case .allSettings: "general"
            case .group(let group): group.id.rawValue
            case .connection(let category): "connections." + category.rawValue
            case .keyboard: "keyboard"
            }
        }
        var title: String {
            switch self {
            case .allSettings: "All Settings"
            case .group(let group): group.title
            case .connection(let category): category.title
            case .keyboard: "Keyboard"
            }
        }
        var section: Section {
            switch self {
            case .allSettings, .group: .general
            case .connection: .connections
            case .keyboard: .keyboard
            }
        }
        var group: SettingGroup? {
            if case .group(let group) = self { return group }
            return nil
        }
    }
    private let store: WorkspaceStore
    private var registry: SettingsRegistry
    private let baseDefinitions: [AnySettingDefinition]
    private struct MicrophoneSettings: Equatable {
        let devices: [MicrophoneDevice]
        let selectedUID: String
        let permissionGranted: Bool
    }
    private var microphoneSettings: MicrophoneSettings?
    private var microphoneRefresh: Task<Void, Never>?
    private var selectedGroup: SettingGroup?
    private var generalOffset = 0.0
    private var highlightedSetting: SettingID?
    private enum Metrics {
        static let inset = SurfaceChrome.contentInset
        static let sidebarWidth = 205.0
        static let connectionsTop = 54.0
        static let bottomInset = 12.0
        static let contentInset = 228.0
        static let controlHeight = SettingsListLayout.controlHeight
        static let controlWidth = 220.0
        static let keyboardRowHeight = 32.0
        static let keyboardTop = 196.0
        static let footerReserve = 128.0

        static func controlsX(width: Double) -> Double { width - inset - controlWidth }
        static func bindingFrame(width: Double, y: Double) -> NSRect {
            NSRect(x: width - inset - 112, y: y + 5, width: 112, height: 22)
        }
    }
    private let searchField = NSTextField()
    private let bindingField = NSTextField()
    private var section: Section = .general
    private var connectionCategory: ConnectionCategory = .models
    private var showingModelAccounts: Bool {
        section == .connections && connectionCategory == .models
    }
    private var base: UserSettings
    private var draft: KeymapDocument {
        didSet { resolvedBindings = nil }
    }
    // Resolving a keymap allocates automatic shortcuts across the whole catalog.
    // Reuse that result while scrolling, including failed/incomplete edits.
    private var resolvedBindings: [CommandID: String]?
    private var dirty = false
    private var applyingKeyboard = false
    private var selectedID: CommandID?
    private var editingBinding = false
    private enum Copy {
        static let navigation = "↑ ↓ Move · ← → Adjust · Return Choose · Tab Category · ⌘F Search"
    }
    private var offset = 0.0
    private var status: String?
    private var generalStatus: String?
    private var registryError: String?
    private var jsonWindow: JSONSettingsWindow?
    private var choices: ChoicePopover?
    private var connectionForm: ConnectionController?
    private let vmKeyFields = Dictionary(uniqueKeysWithValues: TaskVMProvider.allCases.map {
        ($0, NSSecureTextField())
    })
    private var vmChange: (provider: TaskVMProvider, removing: Bool)?
    private var vmStatus: (provider: TaskVMProvider, text: String, tone: UIControls.Tone)?
    private var vmOffset = 0.0
    private var showingVMProviders: Bool { section == .connections && connectionCategory == .vm }

    private var rows: [CommandDefinition] {
        let query = SearchQuery(searchField.stringValue)
        return store.commandRegistry.definitions.filter {
            $0.aliasFor == nil
                && query.score(title: $0.title, keywords: [$0.id.rawValue, $0.scope.rawValue])
                    != nil
        }
    }
    private var searching: Bool { !SearchQuery(searchField.stringValue).isEmpty }
    private var filteredSettings: [AnySettingDefinition] {
        registry.definitions(in: selectedGroup, matching: searchField.stringValue)
    }
    private var categories: [Category] {
        [.allSettings] + registry.groups.map(Category.group)
            + ConnectionCategory.allCases.map(Category.connection) + [.keyboard]
    }
    private var selectedCategory: Category {
        switch section {
        case .general: selectedGroup.map(Category.group) ?? .allSettings
        case .connections: .connection(connectionCategory)
        case .keyboard: .keyboard
        }
    }
    private var persistenceStatus: String {
        if let error = store.settings.error ?? registryError { return error }
        if store.settings.saving || applyingKeyboard { return "Saving…" }
        if section == .general {
            if let generalStatus { return generalStatus }
            if dirty { return "Changes save automatically. Keyboard has unsaved changes." }
            return "Changes save automatically."
        }
        if let status { return status }
        if dirty { return "Unsaved shortcut changes. Apply to save." }
        return "Select a command to edit its shortcut."
    }
    private var categoryTitle: String {
        if section == .keyboard { return Category.keyboard.title }
        if searching { return "Search results" }
        return selectedCategory.title
    }
    private var categoryDetail: String {
        if section == .keyboard {
            return "Find a command, edit its shortcut, then apply your changes."
        }
        if searching {
            let count = filteredSettings.count
            return "\(count) \(count == 1 ? "setting" : "settings") found across all categories."
        }
        return selectedGroup?.detail ?? "Browse every preference, grouped by category."
    }
    init(store: WorkspaceStore, definitions: [AnySettingDefinition] = GeneralSettings.definitions)
        throws
    {
        let registry = try SettingsRegistry(definitions)
        self.registry = registry
        self.baseDefinitions = definitions
        selectedGroup = registry.groups.first
        self.store = store
        base = store.settings.value
        draft = base.keyboard
        try super.init(title: "Settings", width: 920, height: 760)
        connectionForm = try ConnectionController(store: store)
        connectionForm?.embed(in: surface)
        surface.layoutChildren = { [weak self] size in
            self?.layoutConnections(size)
        }
        connectionForm?.surface.keyAction = { [weak self] event in
            guard event.keyCode == 48 else { return false }
            return self?.navigate(event) ?? false
        }
        connectionForm?.surface.isHidden = true
        surface.pixelScrollAction = { [weak self] delta in self?.scroll(delta) }
        surface.acceptsScrollAt = { [weak self] point in
            guard let self else { return false }
            if self.showingVMProviders {
                return self.vmProvidersArea(width: self.surface.bounds.width, height: self.surface.bounds.height)
                    .contains(point.x, point.y)
            }
            guard self.section != .connections else { return false }
            let area =
                self.section == .keyboard
                ? self.keyboardArea(
                    width: self.surface.bounds.width, height: self.surface.bounds.height)
                : self.generalArea(
                    width: self.surface.bounds.width, height: self.surface.bounds.height)
            return area.contains(point.x, point.y)
        }
        textInput(searchField, placeholder: "Search settings…")
        searchField.setAccessibilityLabel("Search settings")
        textInput(bindingField, placeholder: "No shortcut")
        for (provider, field) in vmKeyFields {
            textInput(field, placeholder: "Paste " + provider.title + " API key")
            field.setAccessibilityLabel(provider.title + " API key")
            field.delegate = self
            field.isHidden = true
        }
        searchField.delegate = self
        bindingField.delegate = self
        surface.keyAction = { [weak self] event in self?.navigate(event) ?? false }
        surface.keyEquivalentAction = { [weak self] event in
            guard let self, self.section != .connections,
                event.modifierFlags.intersection([.command, .control, .option]) == .command,
                event.charactersIgnoringModifiers?.lowercased() == "f"
            else { return false }
            self.editingBinding = false
            self.window?.makeFirstResponder(self.searchField)
            self.searchField.selectText(nil)
            self.invalidate()
            return true
        }
        surface.mouseAction = { [weak self] _, _ in
            self?.focusNavigation()
            return false
        }
        store.settings.observe(self) { [weak self] in self?.settingsChanged() }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func showWindow(_ sender: Any?) {
        if let window, !window.isVisible,
            let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? window.screen ?? NSScreen.main
        {
            let placement = SettingsWindowPlacement(
                visibleFrame: screen.visibleFrame, textScale: DesktopAppearance.shared.value.textScale)
            window.minSize = placement.minimumSize
            window.setFrame(placement.frame, display: false)
        }
        microphoneRefresh?.cancel()
        microphoneRefresh = Task { [weak self] in
            repeat {
                let devices = await Task.detached(priority: .utility) {
                    MicrophoneDevices.available()
                }.value
                guard !Task.isCancelled else { return }
                self?.updateMicrophones(devices)
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            } while self?.window?.isVisible == true
        }
        if highlightedSetting == nil { highlightedSetting = filteredSettings.first?.id }
        if showingModelAccounts { connectionForm?.resumeForm() }
        settingsChanged()
        focusNavigation()
        super.showWindow(sender)
    }
    private func updateMicrophones(_ devices: [MicrophoneDevice]) {
        let selected = store.settings.value.voiceInputDeviceUID
        let permissionGranted = DictationTypingPermissions.status == .ready
        let current = MicrophoneSettings(devices: devices, selectedUID: selected, permissionGranted: permissionGranted)
        guard current != microphoneSettings else { return }
        var options =
            [GeneralSettings.automaticMicrophone]
            + devices.map {
                SettingOption(
                    id: $0.uid, title: $0.name,
                    detail: $0.isBuiltIn
                        ? "Mac built-in microphone · stays selected during headphone handoffs"
                        : "Use this microphone only", value: $0.uid)
            }
        if !selected.isEmpty, !devices.contains(where: { $0.uid == selected }) {
            options.append(
                SettingOption(
                    id: selected, title: "Selected microphone unavailable",
                    detail: "Reconnect it or choose Automatic.", value: selected))
        }
        let definitions = baseDefinitions.map {
            if $0.id == GeneralSettings.microphone.id {
                return GeneralSettings.microphone.choices(options)
            }
            if $0.id == GeneralSettings.typingAccessID {
                return GeneralSettings.typingAccess(granted: permissionGranted)
            }
            return $0
        }
        do {
            registry = try SettingsRegistry(definitions)
            microphoneSettings = current
            registryError = nil
        } catch {
            registryError = "Could not refresh settings: \(error.localizedDescription)"
        }
        invalidate()
    }

    private func focusNavigation() {
        editingBinding = false
        window?.makeFirstResponder(surface)
    }

    /// Palette results navigate to the canonical setting rather than creating
    /// a second control or a separate settings document.
    func showSetting(_ id: SettingID) {
        guard let definition = registry[id] else { return }
        searchField.stringValue = ""
        if showingModelAccounts { connectionForm?.dismissForm() }
        section = .general
        selectedGroup = definition.group
        highlightedSetting = id
        showWindow(nil)
        generalOffset = generalLayout(width: surface.bounds.width, height: surface.bounds.height)
            .offset(revealing: id)
        invalidate()
    }

    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        renderCategories(&list, height: height)
        let connecting = section == .connections
        connectionForm?.surface.isHidden = !showingModelAccounts
        connectionForm?.surface.enclosingScrollView?.isHidden = !showingModelAccounts
        searchField.isHidden = connecting
        if !showingVMProviders {
            for field in vmKeyFields.values { field.isHidden = true }
        }

        if connecting {
            bindingField.isHidden = true
            renderConnections(&list, width: width, height: height)
            return
        }
        list.text(
            categoryTitle, Metrics.contentInset, 54, width - Metrics.contentInset - Metrics.inset,
            size: 20)
        list.text(
            categoryDetail, Metrics.contentInset, 84, width - Metrics.contentInset - Metrics.inset,
            size: 11, ink: .muted)
        let searchFocused =
            searchField.currentEditor() != nil
            && window?.firstResponder === searchField.currentEditor()
        let clearState: UIControls.State =
            surface.pressedHit?.value == "search"
            ? .pressed : (surface.hoveredHit?.value == "search" ? .hovered : .normal)
        let search = UIControls.search(
            in: Rect(Metrics.contentInset, 112, width - Metrics.contentInset - Metrics.inset, 36),
            hasQuery: !searchField.stringValue.isEmpty,
            focused: searchFocused, clearState: clearState, into: &list)
        searchField.frame = NSRect(
            x: search.x, y: search.y, width: search.width, height: search.height)
        searchField.placeholderString =
            section == .general ? "Search preferences…" : "Find a command…"
        searchField.setAccessibilityLabel(
            section == .general ? "Search settings" : "Search keyboard shortcuts")
        if section == .keyboard {
            renderKeyboard(&list, width: width, height: height)
        } else {
            bindingField.isHidden = true
            renderGeneral(&list, width: width, height: height)
        }
        list.text(
            Copy.navigation, Metrics.contentInset, height - 112,
            width - Metrics.contentInset - Metrics.inset, size: 10, ink: .muted)
        list.text(
            persistenceStatus, Metrics.contentInset, height - 94,
            width - Metrics.contentInset - Metrics.inset, size: 10, ink: .muted)
        if section == .keyboard {
            button(
                &list, Rect(Metrics.contentInset, height - 60, 126, Metrics.controlHeight),
                "Reset selected", .reset, enabled: selectedID != nil && !applyingKeyboard)
            button(
                &list, Rect(width - Metrics.inset - 108, height - 60, 108, Metrics.controlHeight),
                applyingKeyboard ? "Saving…" : "Apply", .apply, primary: true,
                enabled: dirty && !applyingKeyboard)
        }
    }
    private func layoutConnections(_ size: NSSize) {
        guard showingModelAccounts else { return }
        connectionForm?.layoutEmbedded(in: NSRect(
            x: Metrics.sidebarWidth, y: Metrics.connectionsTop,
            width: max(0, size.width - Metrics.sidebarWidth),
            height: max(0, size.height - Metrics.connectionsTop - Metrics.bottomInset)))
    }

    private func renderConnections(_ list: inout DisplayList, width: Double, height: Double) {
        let x = Metrics.contentInset, contentWidth = width - x - Metrics.inset
        if connectionCategory != .models {
            list.text(connectionCategory.title, x, 66, contentWidth, size: 20)
        }
        switch connectionCategory {
        case .models:
            layoutConnections(NSSize(width: width, height: height))
            connectionForm?.surface.needsDisplay = true
        case .vm:
            renderVMProviders(&list, width: width, height: height)
        case .ssh:
            list.text("Sting discovers hosts from your OpenSSH config.", x, 106, contentWidth, size: 13)
            list.text(
                "Select a host in Workspaces to browse its files or open a terminal there.",
                x, 130, contentWidth, size: 11, ink: .muted)
            button(&list, Rect(x, 162, 152, 36), "Open Workspaces", .connections,
                value: "openSSH", enabled: store.onShowSSHHosts != nil)
        case .devices:
            list.text("Pair an iPhone with this workspace.", x, 106, contentWidth, size: 13)
            list.text(
                "Manage pairing, pause sharing, or revoke access.",
                x, 130, contentWidth, size: 11, ink: .muted)
            button(&list, Rect(x, 162, 152, 36), "Connect iPhone…", .connections,
                value: "openPairing", enabled: store.onShowPhonePairing != nil)
        }
    }
    private func vmProvidersArea(width: Double, height: Double) -> Rect {
        Rect(Metrics.contentInset, 140, max(0, width - Metrics.contentInset - Metrics.inset),
            max(0, height - 140 - Metrics.bottomInset))
    }

    private func vmMaximumOffset(in area: Rect) -> Double {
        let count = Double(TaskVMProvider.allCases.count)
        return max(0, count * VMProviderCardLayout.height + (count - 1) * VMProviderCardLayout.spacing - area.height)
    }

    private func renderVMProviders(_ list: inout DisplayList, width: Double, height: Double) {
        let area = vmProvidersArea(width: width, height: height)
        list.text("Use these connections to run task teams in disposable Linux VMs.",
            area.x, 106, area.width, size: 12, ink: .muted)
        vmOffset = min(vmOffset, vmMaximumOffset(in: area))
        let firstHit = list.hits.count
        list.commands.append(.clip(area))
        for (index, provider) in TaskVMProvider.allCases.enumerated() {
            guard let field = vmKeyFields[provider] else { continue }
            let id = provider.rawValue
            let card = VMProviderCardLayout(x: area.x,
                y: area.y + Double(index) * (VMProviderCardLayout.height + VMProviderCardLayout.spacing) - vmOffset,
                width: area.width)
            let saved = store.hasTaskVMKey(provider)
            let editable = vmChange == nil
            let saving = vmChange?.provider == provider && vmChange?.removing == false
            let removing = vmChange?.provider == provider && vmChange?.removing == true
            list.commands.append(.rounded(card.bounds, 10, .panel))
            list.commands.append(.roundedStroke(card.bounds.inset(0.5), 10, 1, .line))
            list.text(provider.title, card.title.x, card.title.y, card.title.width, size: 15)
            list.text(provider.website + (saved ? " · Key saved" : ""),
                card.site.x, card.site.y, card.site.width, size: 11, ink: .muted)
            button(&list, card.keyHelp, card.keyHelp.width < 109 ? "Key help ↗" : "Get API key ↗",
                .connections, value: "help." + id, accessibilityLabel: provider.title + " API key instructions",
                variant: .ghost)
            UIControls.field(in: card.field, state: editable
                ? (field.currentEditor() == nil ? .normal : .focused) : .disabled, into: &list)
            field.frame = NSRect(x: card.editor.x, y: card.editor.y, width: card.editor.width, height: card.editor.height)
            field.isHidden = card.editor.clipped(to: area) != card.editor
            field.isEditable = editable
            let keyEntered = !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            button(&list, card.save, saving ? "Saving…" : saved ? "Update key" : "Save key",
                .connections, value: "save." + id, primary: true, enabled: editable && keyEntered,
                accessibilityLabel: (saved ? "Update " : "Save ") + provider.title + " API key", loading: saving)
            if saved {
                button(&list, card.remove, removing ? "Removing…" : "Remove key", .connections,
                    value: "remove." + id, enabled: editable,
                    accessibilityLabel: "Remove " + provider.title + " API key", loading: removing, variant: .ghost)
            }
            if let status = vmStatus, status.provider == provider {
                UIControls.inlineFeedback(status.text, tone: status.tone, in: card.feedback, into: &list)
            }
        }
        list.commands.append(.unclip)
        list.clipHits(from: firstHit, to: area)
    }

    private func updateVMKey(_ value: String) {
        let fields = value.split(separator: ".", maxSplits: 1)
        guard fields.count == 2, let provider = TaskVMProvider(rawValue: String(fields[1])),
            let field = vmKeyFields[provider] else { return }
        let removing: Bool
        switch fields[0] {
        case "help":
            NSWorkspace.shared.open(provider.keyInstructions)
            return
        case "save": removing = false
        case "remove": removing = true
        default: return
        }
        guard vmChange == nil else { return }
        let entered = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard removing ? store.hasTaskVMKey(provider) : !entered.isEmpty else { return }
        let key = removing ? nil : entered
        let updating = store.hasTaskVMKey(provider)
        vmChange = (provider, removing)
        vmStatus = nil
        Task {
            defer { vmChange = nil; invalidate() }
            do {
                try await store.saveTaskVMKey(key, for: provider)
                field.stringValue = ""
                let text = removing ? "Key removed." : updating ? "Key updated." : "Key saved."
                vmStatus = (provider, text, .success)
            } catch {
                var detail = error.localizedDescription
                if let key { detail = detail.replacingOccurrences(of: key, with: "••••") }
                vmStatus = (provider, detail, .danger)
            }
        }
    }

    private func renderCategories(_ list: inout DisplayList, height: Double) {
        list.fill(Rect(Metrics.sidebarWidth - 1, Metrics.connectionsTop, 1, height - 78), .line)
        var y = 64.0
        for category in categories {
            let id = category.id, title = category.title
            let selected =
                category == (searching && section == .general ? .allSettings : selectedCategory)
            if category == .connection(.models) {
                list.text("Connections", 30, y + 10, 154, size: 12, ink: .muted)
                y += 32
            }
            let isConnection = category.section == .connections
            let rect = isConnection ? Rect(32, y, 164, 32) : Rect(16, y, 180, 36)
            y += isConnection ? 35 : 40
            let hovered = surface.hoveredHit?.action == .choose && surface.hoveredHit?.value == id
            if selected || hovered {
                list.commands.append(.rounded(rect, 8, selected ? .raised : .panel))
            }
            if selected {
                list.commands.append(.rounded(
                    Rect(rect.x + 2, rect.y + (rect.height - 16) / 2, 3, 16), 1.5, .accent))
            }
            list.text(
                title, rect.x + 14, rect.y + (isConnection ? 8 : 10),
                rect.width - (isConnection ? 24 : 52), size: 12,
                ink: selected ? .text : .muted)
            if category.section == .general {
                let count = registry.definitions(in: category.group).count
                list.commands.append(
                    .centerText(
                        Rect(rect.x + rect.width - 32, rect.y, 24, rect.height), String(count), 10,
                        .muted, false))
            } else if category == .keyboard, dirty {
                list.commands.append(
                    .centerText(
                        Rect(rect.x + rect.width - 32, rect.y, 24, rect.height), "•", 14, .accent,
                        false))
            }
            list.hits.append(
                HitRegion(
                    rect, .choose, id,
                    accessibility: .init(label: (isConnection ? "Connections, " : "") + title
                        + (selected ? ", selected" : "")
                        + (category == .keyboard && dirty ? ", unsaved changes" : ""))))
        }
        button(&list, Rect(24, height - 60, 164, 36), "Settings JSON…", .json)
    }
    private func selectCategory(_ id: String) {
        guard let category = categories.first(where: { $0.id == id }) else { return }
        selectCategory(category)
    }
    private func selectCategory(_ category: Category) {
        let wasShowingModels = showingModelAccounts
        section = category.section
        if case .connection(let target) = category { connectionCategory = target }
        if showingVMProviders { vmOffset = 0 }
        if showingModelAccounts {
            connectionForm?.showAccountsOverview()
            if !wasShowingModels { connectionForm?.resumeForm() }
        }
        if wasShowingModels && !showingModelAccounts { connectionForm?.dismissForm() }
        if section == .general { selectedGroup = category.group }
        choices?.close()
        choices = nil
        searchField.stringValue = ""
        generalOffset = 0
        offset = 0
        selectedID = nil
        highlightedSetting = filteredSettings.first?.id
        focusNavigation()
        invalidate()
    }
    func showModelAccounts() {
        selectCategory(.connection(.models))
        showWindow(nil)
    }
    override func windowWillClose(_ notification: Notification) {
        connectionForm?.dismissForm()
        for field in vmKeyFields.values { field.stringValue = "" }
        super.windowWillClose(notification)
    }
    private func generalArea(width: Double, height: Double) -> Rect {
        Rect(
            Metrics.contentInset - 8, 164, width - Metrics.contentInset - Metrics.inset + 16,
            max(0, height - 292))
    }
    private func generalLayout(width: Double, height: Double) -> SettingsListLayout {
        SettingsListLayout(
            definitions: filteredSettings, viewport: generalArea(width: width, height: height),
            offset: generalOffset, showsHeaders: searching || selectedGroup == nil)
    }
    private func renderGeneral(_ list: inout DisplayList, width: Double, height: Double) {
        let value = store.settings.value
        let area = generalArea(width: width, height: height)
        let layout = generalLayout(width: width, height: height)
        generalOffset = layout.offset
        list.commands.append(.clip(area))
        for header in layout.headers {
            if header.rect.y >= area.y, header.rect.y + 24 <= area.y + area.height {
                list.text(
                    header.group.title.uppercased(), Metrics.contentInset, header.rect.y + 4,
                    width - Metrics.contentInset - Metrics.inset, size: 10, ink: .muted)
            }
        }
        for row in layout.rows where layout.contains(row) {
            let definition = row.definition, y = row.rect.y
            if definition.id == highlightedSetting {
                list.commands.append(
                    .rounded(Rect(area.x, y - 3, area.width, Metrics.controlHeight + 6), 7, .raised)
                )
            }
            let textWidth = Metrics.controlsX(width: width) - Metrics.contentInset - 16
            list.text(
                definition.title, Metrics.contentInset, y + (definition.detail.isEmpty ? 11 : 1),
                textWidth, size: 13)
            if !definition.detail.isEmpty {
                list.text(
                    definition.detail, Metrics.contentInset, y + 22, textWidth, size: 10,
                    ink: .muted)
            }
            let label = definition.label(in: value)
            let controlsX = Metrics.controlsX(width: width)
            let controlState: UIControls.State =
                definition.id == highlightedSetting && window?.firstResponder === surface
                ? .focused : .normal
            if case .action(let command) = definition.control {
                button(
                    &list, Rect(controlsX, y, Metrics.controlWidth, Metrics.controlHeight), label,
                    .run, value: command.rawValue,
                    accessibilityLabel: "\(definition.title), \(definition.detail), \(label)")
            } else if case .text = definition.control {
                button(
                    &list, Rect(controlsX, y, Metrics.controlWidth, Metrics.controlHeight),
                    label.isEmpty ? "Add instructions…" : "Edit instructions…", .select,
                    value: definition.id.rawValue, accessibilityLabel: definition.title)
            } else if case .segments = definition.control {
                let choices = definition.choices(in: value)
                let selected = choices.firstIndex(where: \.selected) ?? 0
                UIControls.segments(choices.map(\.title),
                    selected: selected,
                    in: Rect(controlsX, y, Metrics.controlWidth, Metrics.controlHeight),
                    action: .select, values: choices.map { definition.id.rawValue + ":" + $0.id },
                    focused: controlState == .focused ? selected : nil,
                    position: motion.value(Double(selected), for: "segments:" + definition.id.rawValue),
                    into: &list)
            } else if let on = definition.toggleValue(in: value) {
                UIControls.toggle(
                    label, on: on,
                    in: Rect(
                        controlsX, y, definition.accessory == nil ? Metrics.controlWidth : 70,
                        Metrics.controlHeight),
                    state: controlState,
                    position: motion.value(on ? 1 : 0, for: "setting:" + definition.id.rawValue),
                    action: .select, value: definition.id.rawValue, into: &list)
                // The spoken label includes the setting's name, not just “On”.
                if let last = list.hits.indices.last {
                    list.hits[last].accessibility.label = "\(definition.title), \(label)"
                }
                if let accessory = definition.accessory {
                    button(
                        &list, Rect(controlsX + 82, y, 138, Metrics.controlHeight), accessory.title,
                        .run, value: accessory.command.rawValue,
                        accessibilityLabel: "\(accessory.title) \(definition.title)")
                }
            } else if case .number(let number) = definition.control {
                let id = definition.id.rawValue,
                    current = definition.numberValue(in: value) ?? number.range.lowerBound
                let pressed = surface.pressedHit?.value == id ? surface.pressedHit?.action : nil,
                    hovered = surface.hoveredHit?.value == id ? surface.hoveredHit?.action : nil
                var presses: [HitAction: Double] = [:], hovers: [HitAction: Double] = [:]
                for action in [HitAction.down, .select, .up] {
                    let key = "button:\(action.rawValue):\(id)"
                    presses[action] = motion.value(
                        pressed == action ? 1 : 0, for: key + ":press", style: .press)
                    hovers[action] = motion.value(
                        hovered == action ? 1 : 0, for: key + ":hover", style: .gentle)
                }
                UIStepper.draw(
                    definition.title, value: label, id: id,
                    in: Rect(controlsX, y, Metrics.controlWidth, Metrics.controlHeight),
                    canDecrease: current > number.range.lowerBound,
                    canIncrease: current < number.range.upperBound,
                    focusedAction: controlState == .focused ? .select : nil, pressedAction: pressed,
                    hoveredAction: hovered, presses: presses, hovers: hovers,
                    decreaseAction: .down, selectAction: .select, increaseAction: .up, into: &list)
            } else if let accessory = definition.accessory {
                button(
                    &list, Rect(controlsX, y, 70, Metrics.controlHeight), label, .select,
                    value: definition.id.rawValue,
                    accessibilityLabel: "\(definition.title), \(label)")
                button(
                    &list, Rect(controlsX + 82, y, 138, Metrics.controlHeight), accessory.title,
                    .run, value: accessory.command.rawValue,
                    accessibilityLabel: "\(accessory.title) \(definition.title)")
            } else {
                let rect = Rect(controlsX, y, Metrics.controlWidth, Metrics.controlHeight)
                UIControls.field(in: rect, state: controlState, into: &list)
                list.text(label, controlsX + 12, y + 10, Metrics.controlWidth - 44, size: 12)
                list.commands.append(
                    .icon(
                        Rect(controlsX + Metrics.controlWidth - 28, y + 11, 14, 14), .chevronDown,
                        .muted))
                list.hits.append(
                    HitRegion(
                        rect, .select, definition.id.rawValue,
                        accessibility: .init(label: "\(definition.title), \(label)")))
            }
        }
        if layout.rows.isEmpty { emptyState("No settings found", in: area, into: &list) }
        list.commands.append(.unclip)
    }
    private func keyboardArea(width: Double, height: Double) -> Rect {
        Rect(
            Metrics.contentInset - 8, Metrics.keyboardTop,
            width - Metrics.contentInset - Metrics.inset + 16,
            max(0, height - Metrics.keyboardTop - Metrics.footerReserve))
    }
    private func renderKeyboard(_ list: inout DisplayList, width: Double, height: Double) {
        list.text(
            "COMMAND", Metrics.contentInset, 172, width - Metrics.contentInset - 254, size: 9,
            ink: .muted)
        list.text("MODE", width - 233, 172, 80, size: 9, ink: .muted)
        list.text("SHORTCUT", width - 132, 172, 110, size: 9, ink: .muted)
        let area = keyboardArea(width: width, height: height)
        let commands = rows
        offset = min(
            max(0, offset), max(0, Double(commands.count) * Metrics.keyboardRowHeight - area.height)
        )
        var bindingVisible = false
        list.commands.append(.clip(area))
        for (index, row) in commands.enumerated() {
            let y = area.y + Double(index) * Metrics.keyboardRowHeight - offset
            guard y + Metrics.keyboardRowHeight >= area.y, y < area.y + area.height else {
                continue
            }
            let rect = Rect(area.x, y, area.width, Metrics.keyboardRowHeight)
            if row.id == selectedID {
                list.commands.append(.rounded(rect, 7, .raised))
            } else if index % 2 == 1 {
                list.fill(rect, .panel)
            }
            list.text(
                row.title, Metrics.contentInset, y + 8, width - Metrics.contentInset - 254, size: 12
            )
            let scope = row.scope == .sourceVisual ? "Source Visual" : row.scope.rawValue.capitalized
            list.text(scope, width - 233, y + 9, 80, size: 10, ink: .muted)
            if editingBinding, row.id == selectedID, y >= area.y,
                y + Metrics.keyboardRowHeight <= area.y + area.height
            {
                UIControls.field(
                    in: Rect(width - Metrics.inset - 120, y + 4, 120, 24), state: .focused,
                    into: &list)
                bindingField.frame = Metrics.bindingFrame(width: width, y: y)
                bindingVisible = true
            } else {
                list.text(
                    binding(for: row.id), width - 132, y + 8, 110, size: 11, ink: .accent,
                    mono: true)
            }
            let target = rect.clipped(to: area)
            if target.height > 0 {
                list.hits.append(
                    HitRegion(
                        target, .select, row.id.rawValue,
                        accessibility: .init(label:
                            "\(row.title), \(scope), \(binding(for: row.id))")))
            }
        }
        if commands.isEmpty { emptyState("No shortcuts found", in: area, into: &list) }
        bindingField.isHidden = !bindingVisible
        list.commands.append(.unclip)
    }
    private func emptyState(_ title: String, in area: Rect, into list: inout DisplayList) {
        list.commands.append(
            .centerText(Rect(area.x, area.y + 64, area.width, 26), title, 14, .text, false))
        list.commands.append(
            .centerText(
                Rect(area.x, area.y + 96, area.width, 24),
                "Try a different name or clear the search.", 12, .muted, false))
    }
    override func handle(_ hit: HitRegion) {
        switch hit.action {
        case .choose:
            selectCategory(hit.value)
        case .select:
            if section == .general {
                let parts = hit.value.split(separator: ":", maxSplits: 1)
                guard let id = parts.first, let definition = registry[SettingID(rawValue: String(id))] else { return }
                highlightedSetting = definition.id
                if case .segments = definition.control, parts.count == 2 {
                    apply(.select(String(parts[1])), to: definition)
                } else {
                    change(definition, at: hit.rect)
                }
            } else {
                beginEditingBinding(CommandID(rawValue: hit.value))
            }
        case .reset:
            if hit.value == "search" {
                clearSearch()
                return
            }
            if let selectedID {
                draft.bindings.removeValue(forKey: selectedID.rawValue)
                bindingField.stringValue = binding(for: selectedID)
                dirty = true
                status = "Default restored. Apply to save."
            }
        case .run:
            let command = CommandID(rawValue: hit.value)
            let isAction = registry.definitions.contains {
                if case .action(let value) = $0.control { return value == command }
                return false
            }
            guard registry.accessory(for: command) != nil || isAction else { return }
            store.perform(command)
        case .up, .down:
            guard section == .general, let definition = registry[SettingID(rawValue: hit.value)]
            else { return }
            highlightedSetting = definition.id
            apply(.adjust(hit.action == .up ? 1 : -1), to: definition)
        case .connections:
            if hit.value == "openSSH" {
                store.onShowSSHHosts?()
            } else if hit.value == "openPairing" {
                store.onShowPhonePairing?()
            } else if connectionCategory == .vm {
                updateVMKey(hit.value)
            }
        case .apply: applyKeyboard()
        case .json: openJSON()
        default: break
        }
        invalidate()
    }
    /// Only the canvas receives navigation keys. Native search and shortcut
    /// fields keep their ordinary text editing behavior until Escape or Return.
    private func navigate(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if event.keyCode == 48 {
            let choices = categories
            let index = choices.firstIndex(of: selectedCategory) ?? 0
            let direction = event.modifierFlags.contains(.shift) ? -1 : 1
            selectCategory(choices[(index + direction + choices.count) % choices.count])
            return true
        }
        if section == .connections {
            guard event.keyCode == 36 else { return false }
            switch connectionCategory {
            case .models, .vm: return false
            case .ssh: store.onShowSSHHosts?()
            case .devices: store.onShowPhonePairing?()
            }
            return true
        }
        let direction: Int
        if event.keyCode == 125 || key == "j" {
            direction = 1
        } else if event.keyCode == 126 || key == "k" {
            direction = -1
        } else {
            direction = 0
        }
        if direction != 0 {
            if section == .general {
                moveSetting(by: direction)
            } else {
                moveCommand(by: direction)
            }
            invalidate()
            return true
        }
        if section == .keyboard {
            guard event.keyCode == 36, let selectedID else { return false }
            beginEditingBinding(selectedID)
            invalidate()
            return true
        }
        guard let id = highlightedSetting,
            let definition = filteredSettings.first(where: { $0.id == id })
        else { return false }
        if event.keyCode == 123 || event.keyCode == 124 || key == "h" || key == "l" {
            let step = event.keyCode == 123 || key == "h" ? -1 : 1
            adjust(definition, by: step)
            return true
        }
        guard event.keyCode == 36 else { return false }
        change(definition, at: settingRect(id))
        return true
    }
    private func moveSetting(by direction: Int) {
        let layout = generalLayout(width: surface.bounds.width, height: surface.bounds.height),
            rows = layout.rows
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.definition.id == highlightedSetting }
        let index = current.map { min(rows.count - 1, max(0, $0 + direction)) } ?? 0
        highlightedSetting = rows[index].definition.id
        generalOffset = layout.offset(revealing: rows[index].definition.id)
    }
    private func settingRect(_ id: SettingID) -> Rect {
        let layout = generalLayout(width: surface.bounds.width, height: surface.bounds.height)
        let y = layout.rows.first { $0.definition.id == id }?.rect.y ?? layout.viewport.y
        return Rect(
            Metrics.controlsX(width: surface.bounds.width), y, Metrics.controlWidth,
            Metrics.controlHeight)
    }
    private func beginEditingBinding(_ id: CommandID) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        selectedID = id
        let y = Double(index) * Metrics.keyboardRowHeight
        let viewport = keyboardArea(width: surface.bounds.width, height: surface.bounds.height)
            .height
        if y < offset { offset = y }
        if y + Metrics.keyboardRowHeight > offset + viewport {
            offset = max(0, y + Metrics.keyboardRowHeight - viewport)
        }
        editingBinding = true
        bindingField.stringValue = binding(for: id)
        bindingField.frame = Metrics.bindingFrame(
            width: surface.bounds.width,
            y: Metrics.keyboardTop + Double(index) * Metrics.keyboardRowHeight - offset)
        bindingField.isHidden = false
        window?.makeFirstResponder(bindingField)
        bindingField.selectText(nil)
    }
    private func moveCommand(by direction: Int) {
        let commands = rows
        guard !commands.isEmpty else { return }
        let current = commands.firstIndex { $0.id == selectedID }
        let index = current.map { min(commands.count - 1, max(0, $0 + direction)) } ?? 0
        selectedID = commands[index].id
        let y = Double(index) * Metrics.keyboardRowHeight
        let viewport = keyboardArea(width: surface.bounds.width, height: surface.bounds.height)
            .height
        if y < offset { offset = y }
        if y + Metrics.keyboardRowHeight > offset + viewport {
            offset = max(0, y + Metrics.keyboardRowHeight - viewport)
        }
    }
    private func adjust(_ definition: AnySettingDefinition, by step: Int) {
        switch definition.control {
        case .action, .text: return
        case .toggle: apply(.toggle, to: definition)
        case .number: apply(.adjust(Double(step)), to: definition)
        case .segments, .choice:
            let options = definition.choices(in: store.settings.value)
            guard !options.isEmpty else { return }
            let current = options.firstIndex(where: \.selected) ?? 0
            let index = (current + step + options.count) % options.count
            apply(.select(options[index].id), to: definition)
        }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool
    {
        guard
            selector == #selector(NSResponder.cancelOperation(_:))
                || selector == #selector(NSResponder.insertNewline(_:))
        else { return false }
        if selector == #selector(NSResponder.insertNewline(_:)),
            let provider = vmKeyFields.first(where: { $0.value === control })?.key
        {
            updateVMKey("save." + provider.rawValue)
            invalidate()
            return true
        }
        if control === searchField, selector == #selector(NSResponder.cancelOperation(_:)) {
            clearSearch()
        }
        focusNavigation()
        invalidate()
        return true
    }
    func controlTextDidBeginEditing(_ notification: Notification) { invalidate() }
    func controlTextDidEndEditing(_ notification: Notification) { invalidate() }
    private func clearSearch() {
        searchField.stringValue = ""
        controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: searchField))
    }
    private func change(_ definition: AnySettingDefinition, at rect: Rect) {
        switch definition.control {
        case .action(let command): store.perform(command)
        case .text(let help): editText(definition, help: help)
        case .toggle: apply(.toggle, to: definition)
        case .segments: adjust(definition, by: 1)
        case .choice:
            let options = definition.choices(in: store.settings.value)
            showChoices(
                options.map {
                    PopoverChoice(title: $0.title, detail: $0.detail, selected: $0.selected)
                }, at: rect
            ) { [weak self] index in
                guard options.indices.contains(index) else { return }
                self?.apply(.select(options[index].id), to: definition)
            }
        case .number:
            showChoices([PopoverChoice(title: "Reset to default", detail: "")], at: rect) {
                [weak self] _ in
                self?.apply(.reset, to: definition)
            }
        }
    }
    private func editText(_ definition: AnySettingDefinition, help: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = definition.title
        alert.informativeText = help
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 180))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let editor = NSTextView(frame: scroll.bounds)
        editor.isRichText = false
        editor.font = .systemFont(ofSize: 13)
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.setAccessibilityLabel(definition.title)
        editor.string = definition.label(in: store.settings.value)
        scroll.documentView = editor
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = editor
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.apply(.text(editor.string), to: definition)
        }
    }

    private func apply(_ edit: SettingEdit, to definition: AnySettingDefinition) {
        generalStatus = nil
        let base = store.settings.value
        var edited = base
        do {
            try definition.apply(edit, in: &edited)
            try store.settings.apply(edited, base: base)
        } catch {
            generalStatus = error.localizedDescription
            invalidate()
        }
    }
    private func showChoices(
        _ items: [PopoverChoice], at rect: Rect, choose: @escaping (Int) -> Void
    ) {
        do {
            choices = try ChoicePopover(
                title: "", choices: items, choose: choose,
                dismissed: { [weak self] in self?.choices = nil })
            choices?.show(
                above: NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
                in: surface)
        } catch { generalStatus = error.localizedDescription }
    }
    override func scroll(_ delta: Double) {
        if showingVMProviders {
            let area = vmProvidersArea(width: surface.bounds.width, height: surface.bounds.height)
            vmOffset = min(vmMaximumOffset(in: area), max(0, vmOffset + delta))
        } else if section == .keyboard {
            offset = min(
                max(
                    0,
                    Double(rows.count) * Metrics.keyboardRowHeight
                        - keyboardArea(width: surface.bounds.width, height: surface.bounds.height)
                        .height), max(0, offset + delta))
        } else {
            let height = generalArea(width: surface.bounds.width, height: surface.bounds.height)
                .height
            let maximum = max(
                0,
                generalLayout(width: surface.bounds.width, height: surface.bounds.height)
                    .contentHeight - height)
            generalOffset = min(maximum, max(0, generalOffset + delta))
        }
    }
    func controlTextDidChange(_ notification: Notification) {
        if let provider = vmKeyFields.first(where: { $0.value === notification.object as AnyObject? })?.key {
            if vmStatus?.provider == provider { vmStatus = nil }
        } else if notification.object as AnyObject? === searchField {
            offset = 0
            generalOffset = 0
            selectedID = nil
            editingBinding = false
            highlightedSetting = filteredSettings.first?.id
        } else if let selectedID {
            draft.bindings[selectedID.rawValue] = bindingField.stringValue
            dirty = true
            status = "Changes pending. Apply to validate and save."
        }
        invalidate()
    }
    private func binding(for id: CommandID) -> String {
        if resolvedBindings == nil {
            let registry = try? store.commandRegistry.applying(draft)
            resolvedBindings = Dictionary(
                uniqueKeysWithValues: store.commandRegistry.definitions.map {
                    ($0.id, registry?.binding(for: $0.id) ?? draft.bindings[$0.id.rawValue] ?? "")
                })
        }
        return resolvedBindings?[id] ?? ""
    }
    private func settingsChanged() {
        resolvedBindings = nil
        if !dirty {
            base = store.settings.value
            draft = base.keyboard
            if let selectedID { bindingField.stringValue = binding(for: selectedID) }
        }
        invalidate()
    }
    private func applyKeyboard() {
        guard dirty, !applyingKeyboard else { return }
        var edited = base
        edited.keyboard = draft
        do {
            let submitted = draft
            let task = try store.settings.apply(edited, base: base)
            applyingKeyboard = true
            invalidate()
            Task { [weak self] in
                do {
                    try await task.value
                    guard let self else { return }
                    self.applyingKeyboard = false
                    self.dirty =
                        self.draft.version != submitted.version
                        || self.draft.bindings != submitted.bindings
                    self.base = self.store.settings.value
                    self.base.keyboard = submitted
                    self.status =
                        self.dirty
                        ? "Saved. New shortcut edits are pending."
                        : "Saved. Keyboard shortcuts are live."
                    self.settingsChanged()
                } catch {
                    self?.applyingKeyboard = false
                    self?.status = error.localizedDescription
                    self?.invalidate()
                }
            }
        } catch { status = error.localizedDescription }
    }
    private func openJSON() {
        do {
            jsonWindow = try JSONSettingsWindow(settings: store.settings)
            jsonWindow?.showWindow(nil)
        } catch { status = error.localizedDescription }
    }
}

@MainActor
private final class JSONSettingsWindow: SurfaceWindowController, NSTextViewDelegate {
    private let settings: DesktopSettings
    private let editor = EditingTextView()
    private var tools: DocumentLanguageTools?
    private var registration: LanguageServerOverride?
    private var coloring: Task<Void, Never>?
    private let scrollView = NSScrollView()
    private var base: UserSettings
    private var dirty = false
    private var saving = false
    private var message = "Edits are validated before saving."
    private var invalidSource: Data?
    private var loading = true
    init(settings: DesktopSettings) throws {
        self.settings = settings
        base = settings.value
        try super.init(title: "Settings JSON", width: 720, height: 580)
        editor.isRichText = false
        editor.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        editor.string = try settings.json()
        editor.drawsBackground = false
        editor.textColor = .labelColor
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isVerticallyResizable = true
        editor.textContainer?.widthTracksTextView = true
        editor.delegate = self
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.documentView = editor
        surface.addSubview(scrollView)
        editor.save = { [weak self] in self?.saveSettings() }
        configureTools()
        settings.observe(self) { [weak self] in self?.settingsChanged() }
        Task { [weak self] in await self?.loadSource() }
    }
    required init?(coder: NSCoder) { fatalError() }
    func textDidChange(_ notification: Notification) {
        dirty = true
        synchronizeTools()
    }

    private func configureTools() {
        guard let file = settings.file else { return }
        registration = settings.languageServers["json"]
        tools?.close()
        tools = DocumentLanguageTools(editor: editor, host: surface, path: file.path,
            workspace: file.deletingLastPathComponent().path, registration: registration) { [weak self] error in
                self?.message = error
                self?.invalidate()
            }
        editor.languageTools = tools
        synchronizeTools()
    }

    private func synchronizeTools() {
        coloring?.cancel()
        tools?.changed()
        let source = editor.string
        let range = NSRange(location: 0, length: source.utf16.count)
        editor.layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        editor.layoutManager?.removeTemporaryAttribute(.obliqueness, forCharacterRange: range)
        guard let tools else { return }
        coloring = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard let syntax = await tools.semanticSyntax(for: source), let self, !Task.isCancelled,
                source == editor.string, let layout = editor.layoutManager else { return }
            syntax.apply(in: range, to: layout, appearance: DesktopAppearance.shared.value)
        }
    }

    override func windowWillClose(_ notification: Notification) {
        coloring?.cancel()
        tools?.close()
        tools = nil
        super.windowWillClose(notification)
    }

    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        list.text(
            settings.file?.path ?? UserSettings.filename, SurfaceChrome.contentInset, 54,
            width - 2 * SurfaceChrome.contentInset, size: 10, ink: .muted)
        scrollView.frame = NSRect(
            x: SurfaceChrome.contentInset, y: 80, width: width - 2 * SurfaceChrome.contentInset,
            height: height - 172)
        editor.frame.size.width = scrollView.contentSize.width
        list.text(
            message, SurfaceChrome.contentInset, height - 82,
            width - 2 * SurfaceChrome.contentInset, size: 10, ink: .muted)
        button(
            &list, Rect(SurfaceChrome.contentInset, height - 60, 100, 36), "Reload file", .load,
            enabled: !saving && !loading)
        button(
            &list, Rect(width - SurfaceChrome.contentInset - 140, height - 60, 140, 36),
            saving ? "Saving…" : "Save settings", .use, primary: true, enabled: !saving && !loading)
    }
    override func handle(_ hit: HitRegion) {
        guard !saving, !loading else { return }
        if hit.action == .load {
            dirty = false
            invalidSource = nil
            loading = true
            message = "Edits are validated before saving."
            Task { [weak self] in await self?.loadSource() }
            invalidate()
            return
        }
        if hit.action == .use { saveSettings() }
    }

    private func saveSettings() {
        guard !saving, !loading, !editor.hasMarkedText() else { return }
        do {
            let submitted = editor.string
            let edited = try JSONDecoder().decode(UserSettings.self, from: Data(submitted.utf8))
            let task = try settings.apply(edited, base: base, repairing: invalidSource)
            saving = true
            invalidate()
            Task { [weak self] in
                do {
                    try await task.value
                    guard let self else { return }
                    self.saving = false
                    self.base = self.settings.value
                    self.invalidSource = nil
                    self.dirty = self.editor.string != submitted || self.editor.hasMarkedText()
                    if self.dirty {
                        self.message = "Earlier edits saved. New changes remain unsaved."
                        self.invalidate()
                    } else {
                        self.close()
                    }
                } catch {
                    self?.saving = false
                    self?.message = error.localizedDescription
                    self?.invalidate()
                }
            }
        } catch {
            message = error.localizedDescription
            invalidate()
        }
    }
    private func loadSource() async {
        defer {
            loading = false
            invalidate()
        }
        do {
            let data = try await settings.sourceData()
            if let document = try? JSONDecoder().decode(UserSettings.self, from: data) {
                base = document
            } else {
                invalidSource = data
                message = "Fix this JSON, then save to restore settings sync."
            }
            if !dirty {
                editor.string = String(decoding: data, as: UTF8.self)
                synchronizeTools()
            }
        } catch { message = error.localizedDescription }
    }
    private func settingsChanged() {
        if registration != settings.languageServers["json"] { configureTools() }
        if !dirty, !saving, !loading, invalidSource == nil {
            base = settings.value
            if let text = try? settings.json(), editor.string != text {
                editor.string = text
                synchronizeTools()
            }
        }
        invalidate()
    }
}
