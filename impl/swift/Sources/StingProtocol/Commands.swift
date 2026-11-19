import Foundation

public enum CommandScope: String, Codable, Sendable {
    case global, normal, confirmation, notifications
}
public struct CommandDefinition: Codable, Sendable {
    public let id: CommandID
    public let title: String
    public let scope: CommandScope
    public let defaultKey: String?
    public let aliasFor: CommandID?
    public init(
        _ id: CommandID, _ title: String, _ scope: CommandScope = .global, _ key: String? = nil,
        aliasFor: CommandID? = nil
    ) {
        self.id = id
        self.title = title
        self.scope = scope
        self.defaultKey = key
        self.aliasFor = aliasFor
    }
}
public struct KeymapDocument: Codable, Sendable {
    public var version = 1
    /// Empty string explicitly disables a shortcut. Missing entries retain defaults.
    public var bindings: [String: String]
    public init(bindings: [String: String] = [:]) { self.bindings = bindings }
    private enum CodingKeys: String, CodingKey, CaseIterable { case version, bindings }
    public init(from decoder: Decoder) throws {
        self.init()
        try SettingsDecoding.rejectUnknownKeys(in: decoder, allowing: CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        bindings = try values.decodeIfPresent([String: String].self, forKey: .bindings) ?? [:]
    }
}

public struct CommandRegistry: Sendable {
    public let definitions: [CommandDefinition]
    public private(set) var keymap: KeymapDocument
    private var bindings: [CommandID: KeySequence] = [:]
    private var autoBindings: [CommandID: KeySequence] = [:]

    public init(definitions: [CommandDefinition], keymap: KeymapDocument = KeymapDocument()) throws
    {
        try self.init(definitions: definitions, keymap: keymap, preferredAutoBindings: [:])
    }

    private init(
        definitions: [CommandDefinition], keymap: KeymapDocument,
        preferredAutoBindings: [CommandID: KeySequence]
    ) throws {
        self.definitions = definitions
        self.keymap = keymap
        for definition in definitions {
            guard let raw = keymap.bindings[definition.id.rawValue] ?? definition.defaultKey,
                !raw.isEmpty
            else { continue }
            bindings[definition.id] = try KeySequence(raw)
        }
        let unbound = definitions.filter {
            $0.defaultKey == nil && keymap.bindings[$0.id.rawValue] == nil
        }.sorted { $0.id.rawValue < $1.id.rawValue }
        // Keep existing generated keys when an unrelated setting is remapped.
        for definition in unbound {
            guard let preferred = preferredAutoBindings[definition.id],
                isAvailable(preferred, in: definition.scope)
            else { continue }
            bindings[definition.id] = preferred
            autoBindings[definition.id] = preferred
        }
        for definition in unbound where bindings[definition.id] == nil {
            let keys =
                definition.scope == .global
                ? Array("123456789abcdefghijklmnopqrstuvwxyz") : Array("abcdefghijklmnopqrstuvwxyz")
            for key in keys {
                let raw = definition.scope == .global ? "cmd+ctrl+alt+\(key)" : String(key)
                let candidate = try KeySequence(raw)
                guard isAvailable(candidate, in: definition.scope) else { continue }
                bindings[definition.id] = candidate
                autoBindings[definition.id] = candidate
                break
            }
        }
        try validate()
    }

    private func isAvailable(_ candidate: KeySequence, in scope: CommandScope) -> Bool {
        !definitions.contains { definition in
            guard Self.scopesOverlap(scope, definition.scope),
                let existing = bindings[definition.id]
            else { return false }
            return candidate.conflicts(with: existing)
        }
    }

    private static func scopesOverlap(_ first: CommandScope, _ second: CommandScope) -> Bool {
        first == second || first == .global || second == .global
    }

    public func binding(for id: CommandID) -> String? { bindings[id]?.canonical }

    public func resolve(_ chord: String, scope: CommandScope) -> CommandID? {
        guard let sequence = try? KeySequence(chord) else { return nil }
        return definitions.first {
            ($0.scope == .global || $0.scope == scope) && bindings[$0.id] == sequence
        }?.id
    }

    func hasContinuation(after text: String, scope: CommandScope) -> Bool {
        guard let prefix = try? KeySequence(text) else { return false }
        return definitions.contains {
            guard $0.scope == scope, let sequence = bindings[$0.id],
                sequence.chords.count > prefix.chords.count
            else { return false }
            return sequence.chords.starts(with: prefix.chords)
        }
    }

    public func applying(_ keymap: KeymapDocument) throws -> CommandRegistry {
        try CommandRegistry(
            definitions: definitions, keymap: keymap, preferredAutoBindings: autoBindings)
    }

    public func validate() throws {
        guard keymap.version == 1 else {
            throw WorkspaceError.invalid("Unsupported keymap version")
        }
        guard Set(definitions.map(\.id)).count == definitions.count else {
            throw WorkspaceError.invalid("Duplicate command ID")
        }
        let knownIDs = Set(definitions.map { $0.id.rawValue })
        for id in keymap.bindings.keys where !knownIDs.contains(id) {
            throw WorkspaceError.invalid("Unknown command: \(id)")
        }
        var occupied: [(CommandDefinition, KeySequence)] = []
        for definition in definitions {
            guard let sequence = bindings[definition.id], let first = sequence.chords.first else {
                continue
            }
            let chord = sequence.canonical
            guard definition.scope == .normal || sequence.chords.count == 1 else {
                throw WorkspaceError.invalid("Invalid key sequence: \(chord)")
            }
            if definition.scope == .normal && first.isCount {
                throw WorkspaceError.invalid("\(chord) starts with a reserved repeat-count digit")
            }
            if definition.scope == .confirmation
                && (!first.modifiers.isEmpty || first.key.count != 1)
            {
                throw WorkspaceError.invalid("Confirmation shortcuts must be single characters")
            }
            if definition.scope == .global
                && first.modifiers.isDisjoint(with: [.command, .control])
            {
                throw WorkspaceError.invalid(
                    "Global shortcut \(chord) needs cmd or ctrl so it cannot consume typed text")
            }
            if ["cmd+q", "cmd+c", "cmd+x", "cmd+v", "cmd+a", "cmd+z", "cmd+h", "cmd+m"].contains(
                chord)
            {
                throw WorkspaceError.invalid(
                    "\(chord) is reserved for standard Mac editing or window commands")
            }
            for (existing, binding) in occupied
            where Self.scopesOverlap(existing.scope, definition.scope) {
                guard !sequence.conflicts(with: binding) else {
                    throw WorkspaceError.invalid(
                        "\(definition.title) conflicts with \(existing.title): \(chord)")
                }
            }
            occupied.append((definition, sequence))
        }
    }

    public static func canonical(_ value: String) -> String {
        (try? KeySequence(value))?.canonical ?? ""
    }
    public static let catalog: [CommandDefinition] =
        NotificationAction.definitions + TabCommand.definitions + PaneResizeCommand.definitions
        + PaneMoveCommand.definitions + PaneFocusCommand.definitions + [
            .init(.visualRows, "Visual Row Selection", .normal, "shift+v"),
            .init(.nextArrow, "Next Resource (Arrow)", .normal, "down"),
            .init(.previousArrow, "Previous Resource (Arrow)", .normal, "up"),
            .init(.extendNext, "Extend Selection Down", .normal, "shift+j"),
            .init(.extendPrevious, "Extend Selection Up", .normal, "shift+k"),
            .init(.extendDown, "Extend Selection Down (Arrow)", .normal, "shift+down"),
            .init(.extendUp, "Extend Selection Up (Arrow)", .normal, "shift+up"),
            .init(.confirmYes, "Confirm Dialog", .confirmation, "y"),
            .init(.confirmNo, "Cancel Dialog", .confirmation, "n"),
            .init(.undo, "Undo Workspace Change"),
            .init(.repeatLast, "Repeat Last Workspace Action", .normal, "."),
            .init(.connect, "Connect SSH Machine"),
            .init(.disconnect, "Disconnect Remote Machine"),
            .init(.removeRemote, "Remove Remote Machine from Sting…"),
            .init(.restoreSSH, "Restore Removed SSH Machines"),
            .init(.viewAutomatic, "View: Automatic"),
            .init(.viewText, "View: Text"),
            .init(.viewMarkdown, "View: Markdown"),
            .init(.viewImage, "View: Image"),
            .init(.viewHex, "View: Hex"),
            .init(.viewChart, "View: Chart"),
            .init(.removeLine, "Move Selected Item to Trash", .normal, "d d"),
            .init(.palette, "Command Palette", .global, "cmd+k"),
            .init(.voiceEnable, "Voice: Toggle Global Control–Option Shortcut"),
            .init(.meetingStart, "Start Meeting Recording", .global),
            .init(.voiceStop, "Stop Voice Recording", .global),
            .init(.voiceAccess, "Voice: Request Microphone Access"),
            .init(.voiceTypingAccess, "Voice: Enable Typing in Other Apps…"),
            .init(.fileAccess, "Files: Grant Folder Access"),
            .init(.filesHidden, "Files: Toggle Hidden Files", .global, "cmd+shift+."),
            .init(.conversation, "New Conversation", .global, "cmd+n"),
            .init(.workspace, "New Workspace", .global, "cmd+ctrl+n"),
            .init(.addToWorkspace, "Add Folder to Workspace…", .global),
            .init(.resetLayout, "Reset Workspace Layout", .global),
            .init(.folder, "New Group", .global, "cmd+shift+n"),
            .init(.`import`, "Import Files or Folder…", .global, "cmd+shift+i"),
            .init(.split, "Split Pane Right", .global, "cmd+d"),
            .init(.splitDown, "Split Pane Below", .global, "cmd+alt+d"),
            .init(.closePane, "Close Active Pane", .global, "cmd+shift+w"),
            .init(.bufferCommand, "Buffer Command (:q, :qa, :w…)", .normal, ":"),
            .init(.minimizeWindow, "Minimize Window"),
            .init(.zoomWindow, "Maximize / Restore Window"),
            .init(.closeWindow, "Close Window", .global, "cmd+w"),
            .init(.tree, "Show Workspace Tree"),
            .init(.navigationToggle, "Switch Workspace / Tasks", .global, "cmd+ctrl+m"),
            .init(.navigationTree, "Open Workspace Tree", .global, "cmd+shift+e"),
            .init(.navigationTube, "Navigation: Tasks"),
            .init(.newTask, "Start Task…", .global, "cmd+alt+n"),
            .init(.newAgent, "New Agent…"),
            .init(.window, "Open in New Window", .global, "cmd+shift+o"),
            .init(.sidebar, "Toggle Sidebar", .global, "cmd+b"),
            .init(.sidebarSwap, "Move Sidebar to Other Side"),
            .init(.inspector, "Toggle Inspector", .global, "cmd+shift+b"),
            .init(.rename, "Rename Item…", .global, "cmd+shift+r"),
            .init(.cancel, "Stop Selected Process", .global, "cmd+."),
            .init(.remove, "Remove Selected Resource…", .global, "cmd+backspace"),
            .init(.composer, "Focus Composer", .global, "cmd+l"),
            .init(.save, "Save Document", .global, "cmd+s"),
            .init(.directory, "Open Folder…", .global, "cmd+o"),
            .init(.terminal, "New Terminal", .global, "cmd+shift+t"),
            .init(.proxies, "Connections…", .global, "cmd+alt+,"),
            .init(.keymap, "Edit Keyboard Shortcuts…", .global, "cmd+alt+k", aliasFor: .settings),
            .init(.notifications, "Notifications…", .normal, "n"),
            .init(.debugCopy, "Copy Debug Report"),
            .init(.debugFPS, "Debug: Toggle FPS Counter"),
            .init(.settings, "Settings…", .global, "cmd+,"),
            .init(.textSizeIncrease, "Increase Text Size", .global, "cmd+="),
            .init(
                .textSizeIncreasePlus, "Increase Text Size (+)", .global, "cmd+plus",
                aliasFor: .textSizeIncrease),
            .init(.textSizeDecrease, "Decrease Text Size", .global, "cmd+-"),
            .init(.textSizeReset, "Reset Text Size", .global, "cmd+0"),
            .init(.discover, "Refresh Resources", .global, "cmd+r"),
            .init(.refresh, "Refresh Selected Resource", .normal, "r", aliasFor: .discover),
            .init(.slots, "Configure Metric Slots…"),
            .init(.guides, "Appearance: Toggle Tree Guides"),
            .init(.themeSting, "Theme: Sting"),
            .init(.themeGruvbox, "Theme: Gruvbox"),
            .init(.themeMirage, "Theme: Ayu Mirage"),
            .init(.themeAtomDark, "Theme: Atom Dark"),
            .init(.themeLight, "Theme: Light"),
            .init(.themePaper, "Theme: Paper"),
            .init(.themeGlass, "Appearance: Enable Glass", aliasFor: .styleGlass),
            .init(.styleGlass, "Appearance: Toggle Glass"),
            .init(.glassBlur, "Glass: Toggle Background Blur"),
            .init(.glassOpacity, "Glass: Adjust Blur & Opacity…"),
            .init(.glassOpacityIncrease, "Glass: Increase Opacity"),
            .init(.glassOpacityDecrease, "Glass: Decrease Opacity"),
            .init(.glassOpacityReset, "Glass: Reset Opacity"),
            .init(.styleRounded, "Appearance: Toggle Rounded Windows"),
            .init(.styleRoundedPanes, "Appearance: Toggle Rounded Panes"),
            .init(.focus, "Edit or Chat", .normal, "i"),
            .init(.askAI, "Ask AI About Resource", .normal, "shift+i"),
            .init(.next, "Next Resource", .normal, "j"),
            .init(.previous, "Previous Resource", .normal, "k"),
            .init(.collapse, "Collapse or Parent", .normal, "h"),
            .init(.collapseArrow, "Collapse or Parent (Arrow)", .normal, "left"),
            .init(.expand, "Expand or First Child", .normal, "l"),
            .init(.expandArrow, "Expand or First Child (Arrow)", .normal, "right"),
            .init(.nextPane, "Focus Next Pane", .normal, "tab"),
            .init(.firstRow, "First Resource", .normal, "g g"),
            .init(.lastRow, "Last Resource / Nth Resource", .normal, "shift+g"),
            .init(.goRow, "Go to Row…", .normal, "g t"),
            .init(.search, "Find Resource…", .normal, "/"),
        ]
}

public struct NormalKeyState: Sendable {
    public private(set) var digits = ""
    public private(set) var sequence = ""
    public init() {}
    public var pending: String { digits + sequence }
    public mutating func reset() {
        digits = ""
        sequence = ""
    }
    @discardableResult public mutating func removeCountDigit() -> Bool {
        guard sequence.isEmpty, !digits.isEmpty else { return false }
        digits.removeLast()
        return true
    }
    public mutating func consume(_ chord: String, registry: CommandRegistry) -> (
        id: CommandID, count: Int, explicitCount: Bool
    )? {
        guard let parsed = try? KeyChord(chord) else {
            reset()
            return nil
        }
        if parsed.modifiers.isEmpty && NamedKey(rawValue: parsed.key) == .escape {
            reset()
            return nil
        }
        if sequence.isEmpty && parsed.isCount {
            if digits.count < 6 { digits += parsed.key }
            return nil
        }
        let candidate = sequence.isEmpty ? parsed.canonical : sequence + " " + parsed.canonical
        if let id = registry.resolve(candidate, scope: .normal) {
            let result = (id, max(1, Int(digits) ?? 1), !digits.isEmpty)
            reset()
            return result
        }
        if registry.hasContinuation(after: candidate, scope: .normal) {
            sequence = candidate
            return nil
        }
        reset()
        return nil
    }
}
