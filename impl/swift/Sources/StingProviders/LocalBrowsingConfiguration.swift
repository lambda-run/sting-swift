import Foundation
import StingProtocol

/// User-editable discovery inputs. Resource contents always come from the filesystem.
public struct LocalBrowsingConfiguration: Codable, Sendable {
    public static let filename = "filesystem.json"
    private static let defaultDirectories: [String] = []
    private static let defaultProjectSearch: [String] = []
    public var includedDirectories: [String]
    public var projectSearchDirectories: [String]

    /// Recognize only the old shipped configuration, not user-selected folders.
    public var usesLegacyAutomaticDiscovery: Bool {
        includedDirectories == ["/", "~"]
            && projectSearchDirectories == ["~/Developer", "~/Projects", "~/Code", "~/Desktop"]
    }

    public init(includedDirectories: [String]? = nil, projectSearchDirectories: [String]? = nil) {
        self.includedDirectories = includedDirectories ?? Self.defaultDirectories
        self.projectSearchDirectories = projectSearchDirectories ?? Self.defaultProjectSearch
    }

    public static func load(from file: URL?) throws -> Self {
        guard let file else { return Self() }
        guard FileManager.default.fileExists(atPath: file.path) else {
            let value = Self()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try PrivateStorage.write(encoder.encode(value), to: file)
            return value
        }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        for path in value.includedDirectories + value.projectSearchDirectories {
            guard
                path.hasPrefix(FilesystemConvention.root) || path == FilesystemConvention.homeAlias
                    || path.hasPrefix(FilesystemConvention.homePrefix),
                !path.contains("\0")
            else {
                throw WorkspaceError.invalid(
                    "Browsing directories must be absolute paths or start with ~/.")
            }
        }
        return value
    }

    public func resolve(_ path: String, home: URL) -> URL {
        if path == FilesystemConvention.homeAlias { return home.standardizedFileURL }
        if path.hasPrefix(FilesystemConvention.homePrefix) {
            return home.appendingPathComponent(
                String(path.dropFirst(FilesystemConvention.homePrefix.count))
            ).standardizedFileURL
        }
        return URL(fileURLWithPath: path).standardizedFileURL
    }
}
