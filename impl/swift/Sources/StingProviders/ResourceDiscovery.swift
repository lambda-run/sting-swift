import Foundation
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif
import StingProtocol

public enum FilesystemConvention {
    public static let root = "/"
    static let currentDirectory = "."
    static let homeAlias = "~"
    static let homePrefix = "~/"
    static let hiddenPrefix = "."
    static let homeTitle = "Home"
}

private enum ProjectDiscoveryPolicy {
    static let manifests = [
        ".git", "Package.swift", "go.mod", "package.json", "pyproject.toml", "Cargo.toml",
    ]
}

private enum SSHConfigSyntax {
    enum Directive: String { case host, include }
    static let relativePath = ".ssh/config"
    static let maximumIncludeDepth = 8
    static let maximumFiles = 32
    static let maximumFileBytes = 1_048_576
    static let tokenPattern = "\"[^\"]*\"|'[^']*'|[^\\s]+"
    static let comment: Character = "#"
    static let quotes = CharacterSet(charactersIn: "\"'")
    static let patterns = CharacterSet(charactersIn: "*?[]!")
    static let optionPrefix = "-"
}

private enum SSHInvocation {
    static let executable = "/usr/bin/ssh"
    static let option = "-o"
    static let endOptions = "--"
    static let arguments = [
        "-T", option, "BatchMode=yes", option, "ConnectTimeout=8", option,
        "StrictHostKeyChecking=yes",
    ]
    static let sharing = [option, "ControlMaster=auto", option, "ControlPersist=60"]
    static let controlPath = "ControlPath="
    static let socketName = "%C"
    static let socketDirectoryPrefix = "/tmp/sting-ssh-"
    static let socketNameReserve = 44
    static let socketPathLimit = 104
    static let remoteHome = "\"$HOME\""
    static let changeDirectory = "cd -- "
    static let andThen = " && "
    static let quote = "'"
    static let escapedQuote = "'\\''"
}

public protocol ResourceProvider: Sendable {
    func children(of resource: ResourceNode) async throws -> [ResourceNode]
}

public struct LocalMachineDiscovery: Sendable {
    public init() {}
    public func machine(parentID: String) -> ResourceNode {
        ResourceNode(
            parentID: parentID,
            title: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
            content: .machine(host: .local))
    }
}

public struct LocalFilesProvider: ResourceProvider {
    private static let io = FileIO(label: "sting.files.discovery")
    public init() {}
    public func children(of resource: ResourceNode) async throws -> [ResourceNode] {
        try await Self.io.run { try Self.list(resource) }
    }
    private static func list(_ resource: ResourceNode) throws -> [ResourceNode] {
        let path: String
        switch resource.content {
        case .project(let value), .directory(let value): path = value
        default: return []
        }
        let urls = try FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: path),
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey])
        return urls.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }.map { url in
            let values = try? url.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey,
            ])
            var directory = ObjCBool(values?.isDirectory == true)
            if values?.isSymbolicLink == true {
                _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
            }
            let content: NodeContent =
                directory.boolValue ? .directory(path: url.path) : .artifact(path: url.path)
            // Browsing a mount is a projection of the filesystem, distinct from project shortcuts.
            let id = DiscoveryIdentity.localChild(parentID: resource.id, path: url.path)
            var node = ResourceNode(
                id: id, parentID: resource.id, title: url.lastPathComponent, content: content)
            node.isHidden =
                values?.isHidden == true
                || url.lastPathComponent.hasPrefix(FilesystemConvention.hiddenPrefix)
            return node
        }
    }
    public static func roots(
        home: URL, parentID: String,
        configuration: LocalBrowsingConfiguration = LocalBrowsingConfiguration()
    ) -> [ResourceNode] {
        var seen = Set<String>()
        return configuration.includedDirectories.compactMap { path in
            let url = configuration.resolve(path, home: home)
            guard seen.insert(url.path).inserted else { return nil }
            let title =
                url.path == FilesystemConvention.root
                ? FilesystemConvention.root
                : (url == home.standardizedFileURL
                    ? FilesystemConvention.homeTitle : url.lastPathComponent)
            return ResourceNode(
                id: DiscoveryIdentity.filesystemRoot(url.path), parentID: parentID, title: title,
                content: .directory(path: url.path))
        }
    }
    public static func id(_ path: String) -> String { DiscoveryIdentity.file(path) }
    public static func projects(
        home: URL, parentID: String,
        configuration: LocalBrowsingConfiguration = LocalBrowsingConfiguration()
    ) -> [ResourceNode] {
        var candidates = Set<URL>()
        for path in configuration.projectSearchDirectories {
            let root = configuration.resolve(path, home: home)
            let children =
                (try? FileManager.default.contentsOfDirectory(
                    at: root, includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles])) ?? []
            for child in children {
                if ProjectDiscoveryPolicy.manifests.contains(where: {
                    FileManager.default.fileExists(atPath: child.appendingPathComponent($0).path)
                }) {
                    candidates.insert(child)
                }
            }
        }
        return candidates.sorted { $0.path < $1.path }.map {
            ResourceNode(
                id: Self.id($0.path), parentID: parentID, title: $0.lastPathComponent,
                content: .project(path: $0.path))
        }
    }
}

public struct SSHDiscovery: ResourceProvider {
    private static let io = FileIO(label: "sting.ssh.configuration")
    public let config: URL
    public init(config: URL? = nil) {
        self.config =
            config
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                SSHConfigSyntax.relativePath)
    }
    public func children(of resource: ResourceNode) async throws -> [ResourceNode] {
        guard resource.content.isLocalMachine else { return [] }
        return try await Self.io.run {
            try aliases().map {
                ResourceNode(
                    id: DiscoveryIdentity.ssh($0), parentID: resource.id, title: $0,
                    content: .machine(host: MachineAddress(rawValue: $0)))
            }
        }
    }
    public func aliases() throws -> [String] {
        var visited = Set<String>(), hosts = Set<String>()
        let base = config.deletingLastPathComponent()
        func visit(_ url: URL, depth: Int) throws {
            guard depth < SSHConfigSyntax.maximumIncludeDepth,
                visited.count < SSHConfigSyntax.maximumFiles,
                visited.insert(url.standardizedFileURL.path).inserted,
                FileManager.default.fileExists(atPath: url.path)
            else { return }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: SSHConfigSyntax.maximumFileBytes) ?? Data()
            guard data.count < SSHConfigSyntax.maximumFileBytes,
                let text = String(data: data, encoding: .utf8)
            else { return }
            let expression = try NSRegularExpression(pattern: SSHConfigSyntax.tokenPattern)
            for raw in text.components(separatedBy: .newlines) {
                let line = String(
                    raw.split(
                        separator: SSHConfigSyntax.comment, maxSplits: 1,
                        omittingEmptySubsequences: false
                    ).first ?? "")
                let ns = line as NSString
                let tokens = expression.matches(
                    in: line, range: NSRange(location: 0, length: ns.length)
                ).map {
                    ns.substring(with: $0.range).trimmingCharacters(in: SSHConfigSyntax.quotes)
                }
                guard let name = tokens.first?.lowercased(),
                    let directive = SSHConfigSyntax.Directive(rawValue: name)
                else { continue }
                switch directive {
                case .host:
                    for host in tokens.dropFirst()
                    where !host.hasPrefix(SSHConfigSyntax.optionPrefix)
                        && host.rangeOfCharacter(from: SSHConfigSyntax.patterns) == nil
                    { hosts.insert(host) }
                case .include:
                    for pattern in tokens.dropFirst() {
                        let expanded = (pattern as NSString).expandingTildeInPath
                        let target =
                            expanded.hasPrefix(FilesystemConvention.root)
                            ? URL(fileURLWithPath: expanded) : base.appendingPathComponent(expanded)
                        let entries =
                            (try? FileManager.default.contentsOfDirectory(
                                at: target.deletingLastPathComponent(),
                                includingPropertiesForKeys: nil)) ?? []
                        for entry in entries
                        where fnmatch(target.lastPathComponent, entry.lastPathComponent, 0) == 0 {
                            try visit(entry, depth: depth + 1)
                        }
                    }
                }
            }
        }
        try visit(config, depth: 0)
        return hosts.sorted()
    }
}

public struct SSHCommandProvider: CommandProvider {
    public let alias: String
    private let local = LocalProcessProvider()
    public init(alias: String) { self.alias = alias }
    public func waitForCancellation() async { await local.waitForCancellation() }
    public func execute(command: String, directory: String) -> AsyncThrowingStream<
        ProcessEvent, Error
    > {
        let reuse = (try? Self.connectionOptions()) ?? []
        let arguments =
            SSHInvocation.arguments + reuse + [
                SSHInvocation.endOptions, alias,
                Self.remoteScript(command: command, directory: directory),
            ]
        let invocation =
            "exec " + SSHInvocation.executable + " "
            + arguments.map(Self.quote).joined(separator: " ")
        return local.execute(command: invocation, directory: FilesystemConvention.root)
    }
    /// OpenSSH owns connection sharing. Keep sockets short, private and outside the workspace.
    /// A failed check falls back to a fresh connection, never to an untrusted shared socket.
    public static func connectionOptions(directory: URL? = nil) throws -> [String] {
        let directory =
            directory
            ?? URL(fileURLWithPath: SSHInvocation.socketDirectoryPrefix + String(getuid()))
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            do {
                try fm.createDirectory(
                    at: directory, withIntermediateDirectories: false,
                    attributes: [.posixPermissions: 0o700])
            } catch { if !fm.fileExists(atPath: directory.path) { throw error } }
        }
        let attributes = try fm.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
            (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
            let mode = attributes[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0,
            directory.path.utf8.count + SSHInvocation.socketNameReserve
                < SSHInvocation.socketPathLimit
        else { throw WorkspaceError.invalid("SSH socket directory is not private") }
        return SSHInvocation.sharing + [
            SSHInvocation.option,
            SSHInvocation.controlPath
                + directory.appendingPathComponent(SSHInvocation.socketName).path,
        ]
    }
    public static func remoteScript(command: String, directory: String) -> String {
        let target: String
        if directory == FilesystemConvention.currentDirectory
            || directory == FilesystemConvention.homeAlias
        {
            target = SSHInvocation.remoteHome
        } else if directory.hasPrefix(FilesystemConvention.homePrefix) {
            target =
                SSHInvocation.remoteHome + FilesystemConvention.root
                + quote(String(directory.dropFirst(FilesystemConvention.homePrefix.count)))
        } else {
            target = quote(directory)
        }
        return SSHInvocation.changeDirectory + target + SSHInvocation.andThen + command
    }
    public static func quote(_ value: String) -> String {
        SSHInvocation.quote
            + value.replacingOccurrences(of: SSHInvocation.quote, with: SSHInvocation.escapedQuote)
            + SSHInvocation.quote
    }
}
