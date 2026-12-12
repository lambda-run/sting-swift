import Foundation

/// Only read from user settings. A project cannot register a process by opening a file.
public struct LanguageServerOverride: Codable, Sendable, Equatable {
    public let enabled: Bool
    public let executable: String?
    public let language: String?
    public let arguments: [String]

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case enabled, executable, language, arguments
    }

    public init(from decoder: Decoder) throws {
        try SettingsDecoding.rejectUnknownKeys(in: decoder, allowing: CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        executable = try values.decodeIfPresent(String.self, forKey: .executable)
        language = try values.decodeIfPresent(String.self, forKey: .language)
        arguments = try values.decodeIfPresent([String].self, forKey: .arguments) ?? []
        guard enabled || executable != nil || language != nil || !arguments.isEmpty else { return }
        guard let executable, executable.hasPrefix("/"), !executable.contains("\0"),
            let language, !language.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !arguments.contains(where: { $0.contains("\0") })
        else {
            throw WorkspaceError.invalid("A language server needs an absolute executable path and a language ID.")
        }
    }
}
