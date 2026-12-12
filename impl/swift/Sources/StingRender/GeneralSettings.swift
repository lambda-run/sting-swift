import StingProtocol

public enum GeneralSettings {
    public static let group = SettingGroup(
        id: .init(rawValue: "settings.workspace"), title: "Workspace", order: 2,
        detail: "Choose how you navigate resources and browse files.")
    public static let voiceGroup = SettingGroup(
        id: .init(rawValue: "settings.voice"), title: "Voice", order: 3,
        detail:
            "Hold Control–Option to dictate; double-press to start a meeting. Dictation uses the open composer in Sting or a popup outside it. Choose a microphone and optional text cleanup."
    )
    public static let agentGroup = SettingGroup(
        id: .init(rawValue: "settings.ai"), title: "Agent Behavior", order: 4,
        detail: "Choose when to approve agent actions and how to handle follow-up messages.")
    public static let navigation = SettingDefinition<NavigationPresentation>(
        id: SettingID(rawValue: "workspace.navigation"), title: "Workspace navigation",
        group: group, order: 0,
        searchAliases: ["tree", "tube", "agents", "communication map"],
        read: { $0.navigationPresentation }, write: { $0.navigationPresentation = $1 })
    public static let treeGuides = SettingDefinition<Bool>(
        id: SettingID(rawValue: "tree.guides"), title: "Tree guides", group: group, order: 1,
        read: { $0.treeGuides }, write: { $0.treeGuides = $1 })
    public static let treeColumnDividers = SettingDefinition<Bool>(
        id: SettingID(rawValue: "tree.columnDividers"), title: "Tree column dividers", group: group,
        order: 2,
        searchAliases: ["column lines", "vertical dividers", "metric separators"],
        read: { $0.treeColumnDividers }, write: { $0.treeColumnDividers = $1 })
    public static let hiddenFiles = SettingDefinition<Bool>(
        id: SettingID(rawValue: "files.showHidden"), title: "Show hidden files", group: group,
        order: 3,
        read: { $0.showHiddenFiles }, write: { $0.showHiddenFiles = $1 })
    public static let voice = SettingDefinition<Bool>(
        id: SettingID(rawValue: "voice.enabled"), title: "Global voice shortcut", group: voiceGroup,
        order: 0,
        searchAliases: ["dictation", "microphone", "Control Option"],
        read: { $0.voiceEnabled }, write: { $0.voiceEnabled = $1 })
    public static let lineNumbers = SettingDefinition<LineNumberMode>(
        id: .init(rawValue: "transcript.lineNumbers"), title: "Line numbers",
        group: group, order: 4,
        searchAliases: ["absolute", "relative", "gutter", "vim", "hjkl", "goto"],
        read: { $0.lineNumberMode }, write: { $0.lineNumberMode = $1 })
    public static let workspaceLineNumbers = SettingDefinition<Bool>(
        id: .init(rawValue: "workspace.lineNumbers"), title: "Workspace line numbers",
        group: group, order: 5, read: { $0.workspaceLineNumbers },
        write: { $0.workspaceLineNumbers = $1 })
    public static let editorLineNumbers = SettingDefinition<Bool>(
        id: .init(rawValue: "editor.lineNumbers"), title: "Editor line numbers",
        group: group, order: 6, read: { $0.editorLineNumbers }, write: { $0.editorLineNumbers = $1 }
    )
    public static let chatLineNumbers = SettingDefinition<Bool>(
        id: .init(rawValue: "chat.lineNumbers"), title: "Chat line numbers",
        group: group, order: 7, read: { $0.chatLineNumbers }, write: { $0.chatLineNumbers = $1 })
    public static let experimentalLineNumberMovement = SettingDefinition<Bool>(
        id: .init(rawValue: "navigation.experimentalLineNumberMovement"),
        title: "Experimental line number movement", group: group, order: 8,
        searchAliases: ["digits", "debounce", "line jump", "normal mode", "absolute", "experimental"],
        read: { $0.experimentalLineNumberMovement }, write: { $0.experimentalLineNumberMovement = $1 })
    public static let typingAccessID = SettingID(rawValue: "voice.typingAccess")
    public static func typingAccess(granted: Bool) -> AnySettingDefinition {
        .action(
            id: typingAccessID, title: "Type into other apps",
            detail: granted
                ? "Permission granted. Dictation can type into the focused text field."
                : "Accessibility permission is required to type into the focused text field.",
            group: voiceGroup, order: 1,
            searchAliases: ["accessibility", "permission", "typing", "dictation"],
            command: .voiceTypingAccess,
            label: granted ? "Manage permission…" : "Request permission…")
    }
    public static let microphone = SettingDefinition<String>(
        id: SettingID(rawValue: "voice.microphone"), title: "Microphone", group: voiceGroup,
        order: 2,
        searchAliases: ["input", "audio", "headphones", "automatic", "device"],
        read: { $0.voiceInputDeviceUID }, write: { $0.voiceInputDeviceUID = $1 })
    public static let automaticMicrophone = SettingOption(
        id: "", title: "Automatic",
        detail: "Follow system input; fall back to the Mac microphone if no sound arrives.",
        value: "")
    public static let cleanup = SettingDefinition<VoiceCleanupMode>(
        id: SettingID(rawValue: "voice.cleanup"), title: "Dictation cleanup", group: voiceGroup,
        order: 3,
        searchAliases: ["grammar", "format", "concise", "bullet points", "OpenAI", "Luna"],
        read: { $0.voiceCleanup }, write: { $0.voiceCleanup = $1 })
    public static let dictationPrompt = SettingDefinition<DictationPrompt>(
        id: SettingID(rawValue: "voice.prompt"), title: "Dictation prompt", group: voiceGroup,
        order: 4,
        searchAliases: ["cleanup", "wording", "format", "concise", "custom", "instructions"],
        read: { $0.dictationPrompt }, write: { $0.dictationPrompt = $1 })
    public static let customPrompt = SettingDefinition<String>(
        id: SettingID(rawValue: "voice.customPrompt"), title: "Custom dictation instructions",
        group: voiceGroup, order: 5,
        searchAliases: ["prompt", "cleanup", "format", "concise"],
        read: { $0.dictationCustomPrompt }, write: { $0.dictationCustomPrompt = $1 })
    public static let autoQueue = SettingDefinition<Bool>(
        id: SettingID(rawValue: "ai.autoQueue"), title: "Auto queue", group: agentGroup, order: 1,
        searchAliases: ["update", "wait", "interrupt", "subtask", "decisions"],
        read: { $0.autoQueue }, write: { $0.autoQueue = $1 })
    public static let approval = SettingDefinition<ApprovalMode>(
        id: SettingID(rawValue: "ai.approval"), title: "AI action approvals", group: agentGroup,
        order: 0,
        searchAliases: ["permissions", "safety", "confirm actions"],
        read: { $0.approval }, write: { $0.approval = $1 })
    public static let diarization = SettingDefinition<Bool>(
        id: SettingID(rawValue: "voice.diarization"), title: "Identify speakers in recordings",
        group: voiceGroup, order: 6,
        searchAliases: ["diarization", "Nemotron", "speakers", "meeting"],
        read: { $0.voiceDiarization }, write: { $0.voiceDiarization = $1 })

    public static let definitions: [AnySettingDefinition] =
        AppearanceSettings.definitions + [
            autoQueue.toggle(detail: "Automatically choose Update, Wait, Interrupt or Subtask for follow-up messages"),
            treeGuides.toggle(), treeColumnDividers.toggle(),
            lineNumbers.choices(
                LineNumberMode.allCases.map {
                    SettingOption(id: $0.rawValue, title: $0.title, value: $0)
                }, segmented: true),
            workspaceLineNumbers.toggle(), editorLineNumbers.toggle(), chatLineNumbers.toggle(),
            experimentalLineNumberMovement.toggle(detail: "Absolute lines · 1 second pause · Enter to jump"),
            hiddenFiles.toggle(on: "Shown", off: "Hidden"),
            navigation.choices(
                NavigationPresentation.allCases.map {
                    SettingOption(
                        id: $0.rawValue, title: $0.title,
                        detail: $0 == .tree
                            ? "Resource ownership" : "Live agent and tool communication", value: $0)
                }),
            voice.toggle(),
            typingAccess(granted: false),
            microphone.choices([automaticMicrophone]),
            cleanup.choices(
                VoiceCleanupMode.allCases.map {
                    SettingOption(id: $0.rawValue, title: $0.title, detail: $0.detail, value: $0)
                }),
            dictationPrompt.choices(
                DictationPrompt.allCases.map {
                    SettingOption(id: $0.rawValue, title: $0.title, detail: $0.detail, value: $0)
                }),
            customPrompt.text(
                help:
                    "Choose Custom instructions under Dictation prompt to use these instructions. "
                    + "Leave blank to use faithful cleanup. "
                    + "AI cleanup applies to dictations of 150 words or more."),
            diarization.toggle(),
            approval.choices(
                ApprovalMode.allCases.map {
                    SettingOption(id: $0.rawValue, title: $0.title, detail: $0.detail, value: $0)
                }),
        ]
}
