import Foundation

/// A misspelled preference must fail visibly instead of being silently ignored.
public enum SettingsDecoding {
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }
    public static func rejectUnknownKeys<Keys: CodingKey & CaseIterable>(
        in decoder: Decoder, allowing: Keys.Type
    ) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let known = Set(Keys.allCases.map(\.stringValue))
        guard let unknown = values.allKeys.first(where: { !known.contains($0.stringValue) }) else {
            return
        }
        let path = (decoder.codingPath.map(\.stringValue) + [unknown.stringValue]).joined(
            separator: ".")
        throw WorkspaceError.invalid("Unknown setting: \(path)")
    }
}
