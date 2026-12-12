import Foundation
import StingProtocol

private enum DirectoryWire {
    static let header = "STING_DIRECTORY_V1"
    static let end = "done"
    static let separator = "\0"
    static let separatorByte: UInt8 = 0
    static let marker = Data((header + separator).utf8)
    static let entryFieldCount = 2
    enum EntryKind: String { case directory = "d", file = "f" }
}

private enum RemoteReadPolicy {
    static let maximumEntries = 1024
    static let maximumOutput = 1_048_576
    static let previewBytes = 65_536
    static let previewReadBytes = previewBytes + 1
    static let timeoutSeconds = 15
    static let errorDetailBytes = 1024
    static let successExit: Int32 = 0
    static let limitExit: Int32 = 75
}

private enum RemoteFileFailure {
    case notRemoteFile, selectFile, directoryLimit
    case readFailed(host: MachineAddress, detail: String)
    case missingListing, incompleteListing, invalidEntry

    var error: WorkspaceError { .invalid(message) }

    private var message: String {
        switch self {
        case .notRemoteFile: "Not a remote file"
        case .selectFile: "Select a remote file"
        case .directoryLimit:
            "Remote directory exceeds \(RemoteReadPolicy.maximumEntries) entries. Open a smaller directory."
        case .readFailed(let host, let detail):
            "SSH \(host.rawValue): \(detail.isEmpty ? Self.missingErrorDetail : detail)"
        case .missingListing: "SSH returned no directory listing."
        case .incompleteListing: "SSH returned an incomplete directory listing."
        case .invalidEntry: "SSH returned an invalid filename or unsupported filename encoding."
        }
    }

    private static let missingErrorDetail = "remote read failed"
}

private enum SSHFileCommands {
    private static let listInvocation = "sh -c "
    private static let previewInvocation = "head -c "
    private static let endOptions = " -- "

    static let listDirectory = listInvocation + SSHCommandProvider.quote(directoryScript)

    static func preview(path: String) -> String {
        previewInvocation + String(RemoteReadPolicy.previewReadBytes) + endOptions
            + SSHCommandProvider.quote(path)
    }

    private static let directoryScript = """
        [ -r . ] && [ -x . ] || { printf 'Directory is not readable' >&2; exit 1; }
        printf '\(DirectoryWire.header)\\0%s\\0' "$PWD"
        count=0
        for item in "$PWD"/* "$PWD"/.[!.]* "$PWD"/..?*; do
            [ -e "$item" ] || [ -L "$item" ] || continue
            count=$((count + 1))
            [ "$count" -le \(RemoteReadPolicy.maximumEntries) ] || exit \(RemoteReadPolicy.limitExit)
            kind=\(DirectoryWire.EntryKind.file.rawValue)
            [ ! -d "$item" ] || kind=\(DirectoryWire.EntryKind.directory.rawValue)
            printf '%s\\0%s\\0' "$kind" "$item"
        done
        printf '\(DirectoryWire.end)\\0'
        """
}

public struct RemoteFilePreview: Sendable {
    public let data: Data
    public let truncated: Bool
}

/// Lazy remote browsing over the installed OpenSSH client. Filenames are NUL-framed,
/// never split on whitespace or interpreted as commands on the local machine.
public struct SSHFilesProvider: ResourceProvider {
    private let transport: (@Sendable (MachineAddress) -> any CommandProvider)?

    public init(transport: (@Sendable (MachineAddress) -> any CommandProvider)? = nil) {
        self.transport = transport
    }

    public func children(of resource: ResourceNode) async throws -> [ResourceNode] {
        let source: RemoteFileSource
        let directory: String
        switch resource.content {
        case .machine(let host) where !host.isLocal:
            source = RemoteFileSource(machineID: resource.id, host: host)
            directory = FilesystemConvention.currentDirectory
        case .directory(let path), .project(let path):
            guard let origin = resource.remoteFileSource else { return [] }
            source = origin
            directory = path
        default:
            return []
        }
        let data = try await request(
            source: source, directory: directory, command: SSHFileCommands.listDirectory)
        let listing = try Self.decode(data)
        if case .machine = resource.content {
            let home = Self.node(
                path: listing.directory, directory: true, title: FilesystemConvention.homeTitle,
                parentID: resource.id, source: source)
            var roots = [home]
            if listing.directory != FilesystemConvention.root {
                roots.append(
                    Self.node(
                        path: FilesystemConvention.root, directory: true,
                        title: FilesystemConvention.root, parentID: resource.id, source: source))
            }
            return roots
                + listing.entries.map {
                    Self.node(
                        path: $0.path, directory: $0.directory, parentID: home.id, source: source)
                }
        }
        return listing.entries.map {
            Self.node(path: $0.path, directory: $0.directory, parentID: resource.id, source: source)
        }
    }

    public func preview(_ resource: ResourceNode) async throws -> RemoteFilePreview {
        guard let source = resource.remoteFileSource else {
            throw RemoteFileFailure.notRemoteFile.error
        }
        let path: String
        switch resource.content {
        case .artifact(let value), .textFile(let value, _): path = value
        default: throw RemoteFileFailure.selectFile.error
        }
        let data = try await request(
            source: source, directory: FilesystemConvention.currentDirectory,
            command: SSHFileCommands.preview(path: path))
        return RemoteFilePreview(
            data: Data(data.prefix(RemoteReadPolicy.previewBytes)),
            truncated: data.count > RemoteReadPolicy.previewBytes)
    }

    private func request(source: RemoteFileSource, directory: String, command: String) async throws
        -> Data
    {
        let provider = transport?(source.host) ?? SSHCommandProvider(alias: source.host.rawValue)
        let result = try await CommandCapture.read(
            provider: provider, command: command, directory: directory,
            limits: .init(
                bytes: RemoteReadPolicy.maximumOutput, seconds: RemoteReadPolicy.timeoutSeconds))
        if result.status == RemoteReadPolicy.limitExit {
            throw RemoteFileFailure.directoryLimit.error
        }
        guard result.status == RemoteReadPolicy.successExit else {
            let detail = String(
                decoding: result.output.prefix(RemoteReadPolicy.errorDetailBytes), as: UTF8.self
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
            throw RemoteFileFailure.readFailed(host: source.host, detail: detail).error
        }
        return result.output
    }

    private struct Listing {
        struct Entry {
            let path: String
            let directory: Bool
        }
        let directory: String
        let entries: [Entry]
    }

    private static func decode(_ data: Data) throws -> Listing {
        guard let start = data.range(of: DirectoryWire.marker) else {
            throw RemoteFileFailure.missingListing.error
        }
        var fields = data[start.upperBound...].split(
            separator: DirectoryWire.separatorByte, omittingEmptySubsequences: false)
        guard fields.popLast()?.isEmpty == true,
            let end = fields.popLast(),
            String(data: Data(end), encoding: .utf8) == DirectoryWire.end,
            let path = fields.first, let directory = String(data: Data(path), encoding: .utf8),
            directory.hasPrefix(FilesystemConvention.root)
        else {
            throw RemoteFileFailure.incompleteListing.error
        }
        let entryFields = fields.dropFirst()
        guard entryFields.count.isMultiple(of: DirectoryWire.entryFieldCount),
            entryFields.count / DirectoryWire.entryFieldCount <= RemoteReadPolicy.maximumEntries
        else {
            throw RemoteFileFailure.incompleteListing.error
        }
        var entries: [Listing.Entry] = []
        var iterator = entryFields.makeIterator()
        while let kindField = iterator.next() {
            guard
                let type = String(data: Data(kindField), encoding: .utf8).flatMap(
                    DirectoryWire.EntryKind.init(rawValue:)),
                let pathField = iterator.next(),
                let path = String(data: Data(pathField), encoding: .utf8),
                path.hasPrefix(FilesystemConvention.root),
                URL(fileURLWithPath: path).deletingLastPathComponent().path == directory
            else {
                throw RemoteFileFailure.invalidEntry.error
            }
            entries.append(.init(path: path, directory: type == .directory))
        }
        return Listing(
            directory: directory,
            entries: entries.sorted {
                $0.path.localizedStandardCompare($1.path) == .orderedAscending
            })
    }

    private static func node(
        path: String, directory: Bool, title: String? = nil, parentID: String,
        source: RemoteFileSource
    ) -> ResourceNode {
        let name = URL(fileURLWithPath: path).lastPathComponent
        var node = ResourceNode(
            id: DiscoveryIdentity.remoteFile(
                machineID: source.machineID, parentID: parentID, path: path), parentID: parentID,
            title: title ?? name,
            content: directory ? .directory(path: path) : .artifact(path: path))
        node.remoteFileSource = source
        node.isHidden = name.hasPrefix(FilesystemConvention.hiddenPrefix)
        return node
    }

}
