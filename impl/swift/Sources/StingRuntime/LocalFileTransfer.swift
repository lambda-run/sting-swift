import Foundation
import StingProtocol
import StingProviders

struct LocalFileChange: Codable, Sendable {
    let id: String
    let originalParent: String?
    let folderID: String
    let source: URL
    let destination: URL
    let copy: Bool
    var stamp: FileStamp?
    var sourceStamp: FileStamp?
}

struct FileStamp: Codable, Equatable, Sendable {
    let volume: UInt64
    let inode: UInt64
    let size: UInt64
    let modified: Double?

    init(_ attributes: [FileAttributeKey: Any]) {
        volume = (attributes[.systemNumber] as? NSNumber)?.uint64Value ?? 0
        inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate
    }

    static func read(_ path: String) -> Self? {
        try? Self(FileManager.default.attributesOfItem(atPath: path))
    }

    func identifies(_ other: Self) -> Bool {
        inode != 0 && volume == other.volume && inode == other.inode
    }
}

/// Preflight the whole drop and report any changes that complete before an I/O error.
enum LocalFileTransfer {
    static func pathKey(_ path: String) -> String {
        // standardizedFileURL changes its answer once a moved subtree ceases
        // to exist. Compare discovery and workspace paths without probing disk.
        let key = URL(fileURLWithPath: path, isDirectory: false).standardized.path
        #if os(macOS)
            if key.hasPrefix("/private/var/") || key.hasPrefix("/private/tmp/") || key.hasPrefix("/private/etc/") {
                return String(key.dropFirst("/private".count))
            }
        #endif
        return key
    }

    static func preservingFileIDs(
        _ listing: [ResourceNode], parentID: String, in snapshot: WorkspaceSnapshot
    ) -> [ResourceNode] {
        let onDisk = Dictionary(
            snapshot.children(of: parentID).compactMap { node in
                node.content.diskPath.map { (pathKey($0), node.id) }
            }, uniquingKeysWith: { first, _ in first })
        let existing = Dictionary(uniqueKeysWithValues: snapshot.nodes.map { ($0.id, $0) })
        return listing.map { entry in
            var item = entry
            if let path = entry.content.diskPath, let id = onDisk[pathKey(path)] {
                item.id = id
            } else if let old = existing[entry.id],
                old.parentID != parentID || old.content.text != entry.content.text
            {
                item.id = DiscoveryIdentity.folderReference()
            }
            return item
        }
    }

    static func apply(_ changes: [LocalFileChange], undo: Bool = false) throws
        -> (completed: [LocalFileChange], failure: (any Error)?)
    {
        for change in changes { try validate(change, undo: undo) }
        var completed: [LocalFileChange] = []
        for var change in changes {
            do {
                try transfer(change, undo: undo)
                if undo && !change.copy { change.sourceStamp = FileStamp.read(change.source.path) }
                if !undo {
                    change.stamp = FileStamp.read(change.destination.path)
                }
                completed.append(change)
            } catch {
                return (completed, error)
            }
        }
        return (completed, nil)
    }

    private static func validate(_ change: LocalFileChange, undo: Bool) throws {
        let source = undo ? change.destination : change.source
        let destination = undo ? change.source : change.destination
        let manager = FileManager.default
        let attributes = try manager.attributesOfItem(atPath: source.path)
        let type = attributes[.type] as? FileAttributeType
        if source.hasDirectoryPath {
            guard !change.copy, type == .typeDirectory else { throw WorkspaceError.dropRequiresFiles }
            // A second tree or a symlink can point back inside the source.
            let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath()
            let root = source.resolvingSymlinksInPath().path
            guard parent.path != root, !parent.path.hasPrefix(root + "/") else {
                throw WorkspaceError.resourceMoveCycle
            }
        } else if type != .typeRegular && type != .typeSymbolicLink {
            throw WorkspaceError.dropRequiresFiles
        }
        if !undo, let expected = change.sourceStamp, expected != FileStamp(attributes) {
            throw WorkspaceError.droppedFileChanged(source.path)
        }
        if undo {
            let current = FileStamp(attributes)
            guard let previous = change.stamp, previous.identifies(current),
                !change.copy || previous == current
            else { throw WorkspaceError.droppedFileChanged(source.path) }
        }
        if !undo || !change.copy { try requireFree(destination, manager: manager) }
    }

    private static func transfer(_ change: LocalFileChange, undo: Bool) throws {
        let manager = FileManager.default
        if !change.copy {
            try manager.moveItem(at: undo ? change.destination : change.source,
                                 to: undo ? change.source : change.destination)
            return
        }
        if undo {
            guard let stamp = change.stamp,
                FileStamp(try manager.attributesOfItem(atPath: change.destination.path)) == stamp
            else { throw WorkspaceError.copiedFileChanged }
            try manager.removeItem(at: change.destination)
            return
        }
        let temporary = change.destination.deletingLastPathComponent()
            .appendingPathComponent(".sting-copy-" + UUID().uuidString)
        defer { try? manager.removeItem(at: temporary) }
        try manager.copyItem(at: change.source, to: temporary)
        try manager.moveItem(at: temporary, to: change.destination)
    }

    private static func requireFree(_ url: URL, manager: FileManager) throws {
        let directory = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let attributes = try manager.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            throw WorkspaceError.destinationFolderMissing(directory.path)
        }
        do {
            _ = try manager.attributesOfItem(atPath: url.path)
        } catch {
            let code = error as NSError
            if code.domain == NSCocoaErrorDomain
                && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(code.code)
            { return }
            throw error
        }
        throw WorkspaceError.destinationFileExists(url.path)
    }

    static func record(_ changes: [LocalFileChange], in snapshot: inout WorkspaceSnapshot, undo: Bool = false) {
        let index = WorkspaceIndex(snapshot)
        for change in changes {
            if change.copy {
                if undo {
                    snapshot.nodes.removeAll { $0.id == change.id }
                    for position in snapshot.nodes.indices {
                        snapshot.nodes[position].contextIDs = snapshot.nodes[position].contextIDs?
                            .filter { $0 != change.id }
                    }
                } else {
                    snapshot.nodes.append(ResourceNode(
                        id: change.id, parentID: change.folderID,
                        title: change.destination.lastPathComponent,
                        content: .artifact(path: change.destination.path)))
                }
                continue
            }
            recordMove(change, in: &snapshot, index: index, undo: undo)
        }
    }

    private static func recordMove(
        _ change: LocalFileChange, in snapshot: inout WorkspaceSnapshot, index: WorkspaceIndex, undo: Bool
    ) {
        let old = undo ? change.destination : change.source
        let new = undo ? change.source : change.destination
        let original = pathKey(old.path)
        let prefix = original + "/"
        for position in snapshot.nodes.indices {
            let node = snapshot.nodes[position]
            guard let path = node.content.diskPath, path.hasPrefix("/") else { continue }
            let updatedPath: String
            if node.id == change.id {
                snapshot.nodes[position].parentID = undo ? change.originalParent : change.folderID
                updatedPath = new.path
            } else {
                // Other listings of the old parent reconcile their own rows.
                // Explicit links and loaded descendants keep their identities.
                let key = pathKey(path)
                if old.hasDirectoryPath, key.hasPrefix(prefix) {
                    updatedPath = new.path + key.dropFirst(original.count)
                } else {
                    guard key == original else { continue }
                    if DiscoveryIdentity.isFilesystem(node.id) || DiscoveryIdentity.isFile(node.id),
                        let parent = index.node(node.parentID),
                        WorkspaceFolderReference.path(of: parent) != nil { continue }
                    updatedPath = new.path
                }
                guard LocalFileDrop.isLocal(node, in: index) else { continue }
            }
            switch node.content {
            case .directory: snapshot.nodes[position].content = .directory(path: updatedPath)
            case .project: snapshot.nodes[position].content = .project(path: updatedPath)
            case .textFile(_, let body): snapshot.nodes[position].content = .textFile(path: updatedPath, body: body)
            case .artifact: snapshot.nodes[position].content = .artifact(path: updatedPath)
            default: continue
            }
            snapshot.nodes[position].updatedAt = Date()
        }
    }

    static func failure(_ error: any Error, after completed: Int, undo: Bool = false) -> any Error {
        guard completed > 0 else { return error }
        let action = undo ? "undid" : "transferred"
        return WorkspaceError.partialFileTransfer(action: action, completed: completed, detail: error.localizedDescription)
    }
}
