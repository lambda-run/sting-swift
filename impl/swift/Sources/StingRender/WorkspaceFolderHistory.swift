import Foundation
import StingProtocol

/// Recently opened folders are user choices, separate from filesystem discovery.
public struct WorkspaceFolderHistory: Codable, Equatable, Sendable {
    public private(set) var paths: [String] = []
    public var lastOpened: String? { paths.first }
    public init() {}
    private enum CodingKeys: String, CodingKey, CaseIterable { case paths }
    public init(from decoder: Decoder) throws {
        try SettingsDecoding.rejectUnknownKeys(in: decoder, allowing: CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        paths = try values.decodeIfPresent([String].self, forKey: .paths) ?? []
        try validate()
    }

    public mutating func record(_ url: URL) {
        let path = url.standardizedFileURL.path
        paths.removeAll { $0 == path }
        paths.insert(path, at: 0)
        paths = Array(paths.prefix(20))
    }

    public func validate() throws {
        guard paths.count <= 20, Set(paths).count == paths.count,
            paths.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\0") })
        else { throw WorkspaceError.invalid("Recent folders must be unique absolute paths.") }
    }

    public func availableDirectory(fallback: String) -> String {
        guard let path = lastOpened else { return fallback }
        var directory = ObjCBool(false)
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
            && directory.boolValue ? path : fallback
    }
}
