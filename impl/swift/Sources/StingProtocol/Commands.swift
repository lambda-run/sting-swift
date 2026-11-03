import Foundation

public enum CommandScope: String, Codable, Sendable { case global, normal, confirmation, notifications }
public struct CommandDefinition: Codable, Sendable {
    public let id: String
    public let title: String
    public let scope: CommandScope
    public let defaultKey: String?
    public let aliasFor:String?
    public init(_ id:String,_ title:String,_ scope:CommandScope = .global,_ key:String? = nil,aliasFor:String?=nil) {
        self.id=id; self.title=title; self.scope=scope; self.defaultKey=key; self.aliasFor=aliasFor
    }
}
public struct KeymapDocument: Codable, Sendable {
    public var version=1
    /// Empty string explicitly disables a shortcut. Missing entries retain defaults.
    public var bindings:[String:String]
    public init(bindings:[String:String]=[:]) { self.bindings=bindings }
}

public struct CommandRegistry: Sendable {
    public let definitions:[CommandDefinition]
    public private(set) var keymap:KeymapDocument
    private var autoBindings:[String:String]=[:]
    public init(definitions:[CommandDefinition],keymap:KeymapDocument=KeymapDocument()) throws {
        self.definitions=definitions; self.keymap=keymap
        var used=Set(definitions.compactMap { keymap.bindings[$0.id] ?? $0.defaultKey }.map(Self.canonical))
        let keys=Array("123456789abcdefghijklmnopqrstuvwxyz").map(String.init)
        for definition in definitions.sorted(by:{$0.id<$1.id}) where definition.defaultKey==nil && keymap.bindings[definition.id]==nil {
            let candidates=keys.map { definition.scope == .global ? "cmd+ctrl+alt+"+$0:$0 }
            if let key=candidates.first(where:{!used.contains($0)}) { autoBindings[definition.id]=key; used.insert(key) }
        }
        try validate()
    }
    public func binding(for id:String)->String? {
        let value=keymap.bindings[id] ?? definitions.first { $0.id==id }?.defaultKey ?? autoBindings[id]
        guard let value,!value.isEmpty else { return nil }; return Self.canonical(value)
    }
    public func resolve(_ chord:String,scope:CommandScope)->String? {
        let chord=Self.canonical(chord)
        return definitions.first { ($0.scope == .global || $0.scope==scope) && binding(for:$0.id)==chord }?.id
    }
    public func applying(_ keymap:KeymapDocument) throws -> CommandRegistry {
        try CommandRegistry(definitions:definitions,keymap:keymap)
    }
    public func validate() throws {
        guard keymap.version==1 else { throw WorkspaceError.invalid("Unsupported keymap version") }
        guard Set(definitions.map(\.id)).count==definitions.count else { throw WorkspaceError.invalid("Duplicate command ID") }
        for id in keymap.bindings.keys where !definitions.contains(where:{$0.id==id}) { throw WorkspaceError.invalid("Unknown command: \(id)") }
        var occupied:[String:CommandDefinition]=[:]
        for definition in definitions {
            guard let chord=binding(for:definition.id) else { continue }
            let raw=keymap.bindings[definition.id] ?? definition.defaultKey ?? autoBindings[definition.id] ?? ""
            let sequence=chord.split(separator:" ").map(String.init)
            guard !sequence.isEmpty,sequence.count<=3,definition.scope == .normal || sequence.count==1 else { throw WorkspaceError.invalid("Invalid key sequence: \(chord)") }
            for rawKey in raw.split(separator:" ") {
                let rawParts=rawKey.lowercased().split(separator:"+").map(String.init)
                guard rawParts.dropLast().allSatisfy({["cmd","command","ctrl","control","alt","option","shift"].contains($0)}) else { throw WorkspaceError.invalid("Unknown modifier in \(raw)") }
            }
            for item in sequence {
                let parts=item.split(separator:"+").map(String.init)
                guard let key=parts.last,!key.isEmpty,
                      parts.dropLast().allSatisfy({["cmd","ctrl","alt","shift"].contains($0)}),
                      key.count==1 || ["escape","return","tab","up","down","left","right","space","backspace"].contains(key) else { throw WorkspaceError.invalid("Invalid shortcut: \(item)") }
            }
            let parts=sequence[0].split(separator:"+").map(String.init)
            if definition.scope == .confirmation && (parts.count != 1 || parts[0].count != 1) {
                throw WorkspaceError.invalid("Confirmation shortcuts must be single characters")
            }
            if definition.scope == .global && !parts.contains("cmd") && !parts.contains("ctrl") {
                throw WorkspaceError.invalid("Global shortcut \(chord) needs cmd or ctrl so it cannot consume typed text")
            }
            if ["cmd+q","cmd+c","cmd+x","cmd+v","cmd+a","cmd+z","cmd+h","cmd+m"].contains(chord) {
                throw WorkspaceError.invalid("\(chord) is reserved for standard Mac editing or window commands")
            }
            let scopeKey=definition.scope.rawValue+":"+chord
            if let existing=occupied[scopeKey] { throw WorkspaceError.invalid("\(definition.title) conflicts with \(existing.title): \(chord)") }
            if definition.scope == .normal,let existing=occupied["global:"+chord] { throw WorkspaceError.invalid("Shortcut conflicts with global command \(existing.title)") }
            if definition.scope == .global,let existing=occupied["normal:"+chord] { throw WorkspaceError.invalid("Shortcut conflicts with normal-mode command \(existing.title)") }
            occupied[scopeKey]=definition
        }
    }
    public static func canonical(_ value:String)->String {
        let sequence=value.split(separator:" ")
        if sequence.count>1 { return sequence.map { canonical(String($0)) }.joined(separator:" ") }
        let aliases=["command":"cmd","control":"ctrl","option":"alt","esc":"escape","enter":"return"]
        let parts=value.lowercased().split(separator:"+").map { aliases[String($0).trimmingCharacters(in:.whitespaces)] ?? String($0).trimmingCharacters(in:.whitespaces) }
        guard let key=parts.last else { return "" }
        let modifiers=["cmd","ctrl","alt","shift"].filter { parts.dropLast().contains($0) }
        return (modifiers+[key]).joined(separator:"+")
    }
    public static let catalog:[CommandDefinition] = NotificationAction.definitions + PaneResizeCommand.definitions + [
        .init("visualRows","Visual Row Selection",.normal,"shift+v"),
        .init("nextArrow","Next Resource (Arrow)",.normal,"down"),
        .init("previousArrow","Previous Resource (Arrow)",.normal,"up"),
        .init("extendNext","Extend Selection Down",.normal,"shift+j"),
        .init("extendPrevious","Extend Selection Up",.normal,"shift+k"),
        .init("extendDown","Extend Selection Down (Arrow)",.normal,"shift+down"),
        .init("extendUp","Extend Selection Up (Arrow)",.normal,"shift+up"),
        .init("confirmYes","Confirm Dialog",.confirmation,"y"),
        .init("confirmNo","Cancel Dialog",.confirmation,"n"),
        .init("undo","Undo Workspace Change"),
        .init("connect","Connect SSH Machine"),
        .init("view.automatic","View: Automatic"),
        .init("view.text","View: Text"),
        .init("view.markdown","View: Markdown"),
        .init("view.image","View: Image"),
        .init("view.hex","View: Hex"),
        .init("view.chart","View: Chart"),
        .init("removeLine","Move Selected Item to Trash",.normal,"d d"),
        .init("palette","Command Palette",.global,"cmd+k"),
        .init("voice.enable","Voice: Toggle Global Control–Option Shortcut"),
        .init("voice.access","Voice: Request Microphone Access"),
        .init("file.access","Files: Grant Folder Access"),
        .init("files.hidden","Files: Toggle Hidden Files",.global,"cmd+shift+."),
        .init("conversation","New Conversation",.global,"cmd+n"),
        .init("workspace","New Workspace",.global,"cmd+ctrl+n"),
        .init("folder","New Folder",.global,"cmd+shift+n"),
        .init("import","Import Files or Folder…",.global,"cmd+shift+i"),
        .init("split","Split Pane Right",.global,"cmd+d"),
        .init("splitDown","Split Pane Below",.global,"cmd+alt+d"),
        .init("closePane","Close Active Pane",.global,"cmd+shift+w"),
        .init("minimizeWindow","Minimize Window"),
        .init("zoomWindow","Maximize / Restore Window"),
        .init("closeWindow","Close Window",.global,"cmd+w"),
        .init("tree","Open Resource Tree Pane"),
        .init("window","Open in New Window",.global,"cmd+shift+o"),
        .init("sidebar","Toggle Sidebar",.global,"cmd+b"),
        .init("inspector","Toggle Inspector",.global,"cmd+shift+b"),
        .init("rename","Rename Item…",.global,"cmd+shift+r"),
        .init("cancel","Stop Selected Process",.global,"cmd+."),
        .init("remove","Remove Selected Resource…",.global,"cmd+backspace"),
        .init("composer","Focus Composer",.global,"cmd+l"),
        .init("save","Save Document",.global,"cmd+s"),
        .init("directory","Choose Working Directory…",.global,"cmd+shift+d"),
        .init("proxies","Connections…",.global,"cmd+alt+,"),
        .init("keymap","Edit Keyboard Shortcuts…",.global,"cmd+alt+k",aliasFor:"settings"),
        .init("notifications","Notifications…",.normal,"n"),
        .init("debug.copy","Copy Debug Report"),
        .init("settings","Settings…",.global,"cmd+,"),
        .init("discover","Refresh Resources",.global,"cmd+r"),
        .init("slots","Configure Metric Slots…"),
        .init("guides","Appearance: Toggle Tree Guides"),
        .init("theme.sting","Theme: Sting"),
        .init("theme.gruvbox","Theme: Gruvbox"),
        .init("theme.mirage","Theme: Ayu Mirage"),
        .init("theme.atomDark","Theme: Atom Dark"),
        .init("theme.light","Theme: Light"),
        .init("theme.paper","Theme: Paper"),
        .init("theme.glass","Appearance: Enable Glass",aliasFor:"style.glass"),
        .init("style.glass","Appearance: Toggle Glass"),
        .init("glass.blur","Glass: Toggle Background Blur"),
        .init("glass.opacity.increase","Glass: Increase Opacity"),
        .init("glass.opacity.decrease","Glass: Decrease Opacity"),
        .init("glass.opacity.reset","Glass: Reset Opacity"),
        .init("style.rounded","Appearance: Toggle Rounded Corners"),
        .init("focus","Edit or Chat",.normal,"i"),
        .init("askAI","Ask AI About Resource",.normal,"shift+i"),
        .init("next","Next Resource",.normal,"j"),
        .init("previous","Previous Resource",.normal,"k"),
        .init("collapse","Collapse or Parent",.normal,"h"),
        .init("collapseArrow","Collapse or Parent (Arrow)",.normal,"left"),
        .init("expand","Expand or First Child",.normal,"l"),
        .init("expandArrow","Expand or First Child (Arrow)",.normal,"right"),
        .init("nextPane","Focus Next Pane",.normal,"tab"),
        .init("firstRow","First Resource",.normal,"g g"),
        .init("lastRow","Last Resource / Nth Resource",.normal,"shift+g"),
        .init("goRow","Go to Row…",.normal,"g t"),
        .init("search","Find Resource…",.normal,"/")
    ]
}

public struct NormalKeyState:Sendable {
    public private(set) var digits=""
    public private(set) var sequence=""
    public init() {}
    public var pending:String { digits+sequence }
    public mutating func reset() { digits=""; sequence="" }
    public mutating func consume(_ chord:String,registry:CommandRegistry)->(id:String,count:Int,explicitCount:Bool)? {
        if chord=="escape" { reset(); return nil }
        if sequence.isEmpty,chord.count==1,chord.first?.isNumber==true {
            if digits.count<6 { digits += chord }; return nil
        }
        let candidate=sequence.isEmpty ? chord:sequence+" "+chord
        if let id=registry.resolve(candidate,scope:.normal) {
            let result=(id,max(1,Int(digits) ?? 1),!digits.isEmpty); reset(); return result
        }
        if registry.definitions.contains(where:{ $0.scope == .normal && (registry.binding(for:$0.id)?.hasPrefix(candidate+" ") ?? false) }) {
            sequence=candidate; return nil
        }
        reset(); return nil
    }
}
