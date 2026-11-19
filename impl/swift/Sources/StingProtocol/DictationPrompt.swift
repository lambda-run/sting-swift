/// Editing intent is independent of the model used for dictation cleanup.
public enum DictationPrompt: String, Codable, Sendable, CaseIterable {
    case cleanup, concise, custom

    public var title: String {
        switch self {
        case .cleanup: "Clean up · keep my words"
        case .concise: "Format & make concise"
        case .custom: "Custom instructions"
        }
    }
    public var detail: String {
        switch self {
        case .cleanup: "Fix punctuation and grammar while staying true to the original wording."
        case .concise: "Trim repetition and organize thoughts into paragraphs or lists."
        case .custom: "Use your saved instructions. Blank instructions use faithful cleanup."
        }
    }
}
