import Foundation
import StingProtocol

/// Portable, non-secret preferences. Runtime state and credentials are separate.
public struct UserSettings: Codable, Sendable {
    public static let filename = "settings.json"
    public static let currentVersion = 1
    public var version = Self.currentVersion
    public var appearance = Appearance()
    public var keyboard = KeymapDocument()
    public var languageServers: [String: LanguageServerOverride] = [:]
    public var workspaceFolders = WorkspaceFolderHistory()
    public var paneLayout: PaneLayoutMemory?
    public var paneWindows: [String: PaneLayoutMemory] = [:]
    public var treeGuides = true
    public var navigationPresentation: NavigationPresentation = .tree
    public var treeColumnDividers = false
    public var transcriptLineNumbers: LineNumberMode = .absolute
    public var workspaceLineNumbers = true
    public var editorLineNumbers = true
    public var chatLineNumbers = true
    public var experimentalLineNumberMovement = false
    /// The original key is retained so existing line-number preferences migrate unchanged.
    public var lineNumberMode: LineNumberMode {
        get { transcriptLineNumbers }
        set { transcriptLineNumbers = newValue }
    }
    public func lineNumbers(in surface: LineNumberSurface) -> LineNumberMode {
        let enabled: Bool
        switch surface {
        case .workspace: enabled = workspaceLineNumbers
        case .editor: enabled = editorLineNumbers
        case .chat: enabled = chatLineNumbers
        }
        return enabled ? lineNumberMode : .off
    }
    public var showHiddenFiles = false
    public var voiceEnabled = true
    public var voiceInputDeviceUID = ""
    public var voiceCleanup: VoiceCleanupMode = .off
    public var dictationPrompt: DictationPrompt = .cleanup
    public var dictationCustomPrompt = ""
    public var voiceDiarization = false
    public var autoQueue = false
    public var approval: ApprovalMode = .automatic
    public var metricSlots = MetricSlots()
    public var inferenceOptions: [String: InferenceOptions] = [:]

    public init() {}

    public func validate() throws {
        guard version == Self.currentVersion else {
            throw WorkspaceError.unsupportedSettingsVersion(version)
        }
        guard Appearance.paneGapRange.contains(appearance.paneGap) else {
            throw WorkspaceError.invalidPaneSpacing
        }
        guard Appearance.outerPaddingRange.contains(appearance.outerPadding) else {
            throw WorkspaceError.invalidWindowPadding
        }
        guard Appearance.sidebarWidthRange.contains(appearance.sidebarWidth) else {
            throw WorkspaceError.invalidSidebarWidth
        }
        guard Appearance.textScaleRange.contains(appearance.textScale) else {
            throw WorkspaceError.invalidTextSize
        }
        for ext in languageServers.keys {
            guard !ext.isEmpty, ext == ext.lowercased(),
                ext.allSatisfy({ $0.isLetter || $0.isNumber || "-_+".contains($0) })
            else { throw WorkspaceError.invalid("Language server keys must be lowercase extensions without a dot.") }
        }
        try workspaceFolders.validate()
        try paneLayout?.validate()
        guard paneWindows.count <= 32 else {
            throw WorkspaceError.savedWindowLimitExceeded
        }
        for layout in paneWindows.values { try layout.validate() }
        _ = try CommandRegistry(definitions: CommandRegistry.catalog, keymap: keyboard)
        if let opacity = appearance.glassOpacity, !GlassMaterial.opacityRange.contains(opacity) {
            throw WorkspaceError.invalidGlassOpacity
        }
        if let blur = appearance.glassBlurAmount, !GlassMaterial.blurRange.contains(blur) {
            throw WorkspaceError.invalidGlassBlurAmount
        }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case version, appearance, keyboard, languageServers, workspaceFolders, paneLayout, paneWindows, treeGuides,
            navigationPresentation, treeColumnDividers, showHiddenFiles, voiceEnabled,
            voiceInputDeviceUID, voiceCleanup, dictationPrompt, dictationCustomPrompt,
            voiceDiarization, approval, metricSlots,
            inferenceOptions, transcriptLineNumbers, workspaceLineNumbers, editorLineNumbers,
            chatLineNumbers, experimentalLineNumberMovement, autoQueue
    }
    public init(from decoder: Decoder) throws {
        self.init()
        try SettingsDecoding.rejectUnknownKeys(in: decoder, allowing: CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        appearance = try values.decodeIfPresent(Appearance.self, forKey: .appearance) ?? appearance
        paneWindows =
            try values.decodeIfPresent([String: PaneLayoutMemory].self, forKey: .paneWindows) ?? [:]
        workspaceFolders =
            try values.decodeIfPresent(WorkspaceFolderHistory.self, forKey: .workspaceFolders)
            ?? WorkspaceFolderHistory()
        paneLayout = try values.decodeIfPresent(PaneLayoutMemory.self, forKey: .paneLayout)
        languageServers = try values.decodeIfPresent([String: LanguageServerOverride].self, forKey: .languageServers) ?? [:]
        keyboard = try values.decodeIfPresent(KeymapDocument.self, forKey: .keyboard) ?? keyboard
        treeGuides = try values.decodeIfPresent(Bool.self, forKey: .treeGuides) ?? treeGuides
        transcriptLineNumbers =
            try values.decodeIfPresent(LineNumberMode.self, forKey: .transcriptLineNumbers)
            ?? transcriptLineNumbers
        workspaceLineNumbers =
            try values.decodeIfPresent(Bool.self, forKey: .workspaceLineNumbers) ?? true
        editorLineNumbers =
            try values.decodeIfPresent(Bool.self, forKey: .editorLineNumbers) ?? true
        chatLineNumbers = try values.decodeIfPresent(Bool.self, forKey: .chatLineNumbers) ?? true
        experimentalLineNumberMovement = try values.decodeIfPresent(Bool.self, forKey: .experimentalLineNumberMovement) ?? false
        navigationPresentation =
            try values.decodeIfPresent(NavigationPresentation.self, forKey: .navigationPresentation)
            ?? navigationPresentation
        treeColumnDividers =
            try values.decodeIfPresent(Bool.self, forKey: .treeColumnDividers) ?? treeColumnDividers
        showHiddenFiles =
            try values.decodeIfPresent(Bool.self, forKey: .showHiddenFiles) ?? showHiddenFiles
        voiceEnabled = try values.decodeIfPresent(Bool.self, forKey: .voiceEnabled) ?? voiceEnabled
        voiceInputDeviceUID =
            try values.decodeIfPresent(String.self, forKey: .voiceInputDeviceUID) ?? ""
        voiceCleanup =
            try values.decodeIfPresent(VoiceCleanupMode.self, forKey: .voiceCleanup) ?? .off
        dictationPrompt =
            try values.decodeIfPresent(DictationPrompt.self, forKey: .dictationPrompt) ?? .cleanup
        dictationCustomPrompt =
            try values.decodeIfPresent(String.self, forKey: .dictationCustomPrompt) ?? ""
        voiceDiarization = try values.decodeIfPresent(Bool.self, forKey: .voiceDiarization) ?? false
        autoQueue = try values.decodeIfPresent(Bool.self, forKey: .autoQueue) ?? false
        approval = try values.decodeIfPresent(ApprovalMode.self, forKey: .approval) ?? approval
        metricSlots =
            try values.decodeIfPresent(MetricSlots.self, forKey: .metricSlots) ?? metricSlots
        inferenceOptions =
            try values.decodeIfPresent([String: InferenceOptions].self, forKey: .inferenceOptions)
            ?? inferenceOptions
        try validate()
    }
}
