import Foundation

/// A drop onto a real folder. Opening a tab and linking workspace resources use separate commands.
public struct LocalFileDrop: Codable, Sendable {
    public enum Source: Codable, Sendable {
        case resources([String])
        case files([String])
    }

    public struct Entry: Sendable {
        public let resourceID: String?
        public let source: URL
        public let destination: URL
    }

    public static let maximumFiles = 16
    public let source: Source
    public let folderID: String
    public let copy: Bool

    public init(source: Source, folderID: String, copy: Bool) {
        self.source = source
        self.folderID = folderID
        self.copy = copy
    }

    public static func isLocal(_ node: ResourceNode, in index: WorkspaceIndex) -> Bool {
        node.remoteFileSource == nil && !index.ancestors(of: node.id).contains {
            if case .machine(let host) = $0.content { return !host.isLocal }
            return $0.remoteFileSource != nil
        }
    }

    public func entries(in index: WorkspaceIndex) throws -> [Entry] {
        guard let folder = index.node(folderID), Self.isLocal(folder, in: index),
            let path = WorkspaceFolderReference.path(of: folder), path.hasPrefix("/")
        else { throw WorkspaceError.localDropDestinationRequired }
        let directory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        let ancestors = Set(index.ancestors(of: folderID).map(\.id))
        let files: [(id: String?, path: String, isFolder: Bool)]
        switch source {
        case .resources(let ids):
            files = try ids.map { id in
                guard id != folderID, !ancestors.contains(id), let node = index.node(id),
                    Self.isLocal(node, in: index), let path = node.content.diskPath
                else { throw WorkspaceError.localDropFilesRequired }
                let isFolder = node.content.filePath == nil
                if isFolder {
                    // Moving a workspace shortcut or a machine root must never move its backing directory.
                    guard !copy, let parent = index.node(node.parentID),
                        let parentPath = WorkspaceFolderReference.path(of: parent),
                        URL(fileURLWithPath: path, isDirectory: true).deletingLastPathComponent().standardizedFileURL.path
                            == URL(fileURLWithPath: parentPath, isDirectory: true).standardizedFileURL.path
                    else { throw WorkspaceError.nestedFolderMoveRequired }
                }
                return (id, path, isFolder)
            }
        case .files(let paths):
            guard copy else { throw WorkspaceError.externalDropRequiresCopy }
            files = paths.map { (nil, $0, false) }
        }
        guard (1...Self.maximumFiles).contains(files.count) else {
            throw WorkspaceError.dropFileLimitExceeded(Self.maximumFiles)
        }
        var seenSources = Set<String>()
        var seenDestinations = Set<String>()
        let entries: [Entry] = try files.compactMap { id, path, isFolder in
            guard path.hasPrefix("/"), !path.contains("\0") else {
                throw WorkspaceError.absoluteDropPathRequired
            }
            let source = URL(fileURLWithPath: path, isDirectory: isFolder).standardizedFileURL
            guard seenSources.insert(source.path).inserted else { return nil }
            let destination = directory.appendingPathComponent(source.lastPathComponent, isDirectory: isFolder)
            guard source.path != destination.path else { throw WorkspaceError.fileAlreadyInDestination }
            guard seenDestinations.insert(destination.path).inserted else {
                throw WorkspaceError.duplicateDropFilename
            }
            return Entry(resourceID: id, source: source, destination: destination)
        }
        for entry in entries where entry.source.hasDirectoryPath {
            let path = entry.source.path
            guard path != "/", directory.path != path, !directory.path.hasPrefix(path + "/"),
                !seenSources.contains(where: { $0.hasPrefix(path + "/") })
            else { throw WorkspaceError.overlappingDropPaths }
        }
        return entries
    }
}
