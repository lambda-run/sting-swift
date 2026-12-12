import Foundation
import StingProtocol

/// A tab may describe a file itself, or a chat attached to one. Never interpret
/// a remote path as a local Finder location.
public struct TabFileLocation: Equatable, Sendable {
    public let resourceID: String
    public let url: URL

    public static func resolve(_ id: String, in index: WorkspaceIndex) -> Self? {
        guard let node = index.node(id) else { return nil }
        let chain = [node] + index.ancestors(of: id).reversed()
        guard let location = try? CommandLocation.validated(
            resourceID: id, index: index, localFallback: "/"), !location.isRemote,
            !chain.contains(where: { $0.remoteFileSource != nil })
        else { return nil }
        for candidate in chain {
            guard let path = candidate.content.diskPath else { continue }
            guard path.hasPrefix("/") else { return nil }
            return Self(resourceID: candidate.id, url: URL(fileURLWithPath: path))
        }
        return nil
    }
}

/// Paths for the clicked filesystem row, relative to the folder displayed by the tree.
public struct WorktreeFileLocation: Equatable, Sendable {
    public let path: String
    public let relativePath: String?
    public let finderURL: URL?

    public init?(node: ResourceNode, treeRoot: String?, index: WorkspaceIndex) {
        guard let path = node.content.diskPath else { return nil }
        self.path = path
        finderURL = TabFileLocation.resolve(node.id, in: index)?.url
        let chain = index.ancestors(of: node.id) + [node]
        func directory(_ node: ResourceNode) -> String? {
            node.content.isLocalMachine ? "/" : WorkspaceFolderReference.path(of: node)
        }
        let scoped = chain.first { $0.id == treeRoot }.flatMap(directory)
        let project = chain.reversed().compactMap { item -> String? in
            if case .project(let path) = item.content { return path }
            return nil
        }.first
        let root = scoped ?? project ?? chain.compactMap(directory).first
        let windows = path.hasPrefix("\\\\") || path.dropFirst().hasPrefix(":")
        func components(_ value: String) -> [Substring] {
            value.split { $0 == "/" || (windows && $0 == "\\") }
        }
        let parts = components(path)
        if let root {
            let base = components(root)
            guard parts.count >= base.count, zip(parts, base).allSatisfy({ a, b in
                windows ? a.lowercased() == b.lowercased() : a == b
            }) else { relativePath = nil; return }
            let suffix = parts.dropFirst(base.count)
            relativePath = suffix.isEmpty ? "." : suffix.joined(separator: windows ? "\\" : "/")
        } else {
            relativePath = parts.last.map(String.init)
        }
    }
}
