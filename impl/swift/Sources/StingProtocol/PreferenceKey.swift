import Foundation

/// Stable persistence keys. Values must stay compatible with existing installations.
public enum PreferenceKey: String, CaseIterable, Sendable {
    case treeGuides = "Sting.treeGuides"
    case showHiddenFiles = "Sting.showHiddenFiles"
    case notifications = "Sting.notifications"
    case approval = "Sting.approval"
    case slots = "Sting.slots"
    case inferenceOptions = "Sting.inferenceOptions"
    case appearance = "Sting.appearance"
    case voiceEnabled = "Sting.voice.enabled"
    case chatGPTModel = "Sting.ChatGPT.model"
    case chatGPTHost = "Sting.ChatGPT.host"
    case chatGPTClient = "Sting.ChatGPT.client"
}

public extension UserDefaults {
    func object(forKey key: PreferenceKey) -> Any? { object(forKey: key.rawValue) }
    func data(forKey key: PreferenceKey) -> Data? { data(forKey: key.rawValue) }
    func string(forKey key: PreferenceKey) -> String? { string(forKey: key.rawValue) }
    func bool(forKey key: PreferenceKey) -> Bool { bool(forKey: key.rawValue) }
    func set(_ value: Any?, forKey key: PreferenceKey) { set(value, forKey: key.rawValue) }
}
