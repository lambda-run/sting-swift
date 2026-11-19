import Foundation

/// One deletion plan is used for the confirmation and the runtime mutation.
/// Selected descendants are covered by their selected ancestor, never counted twice.
public struct RemovalSelection: Sendable {
    public let selectedIDs: Set<String>
    public let roots: [ResourceNode]
    public let nodes: [ResourceNode]
    public let filePaths: [String]
    public var removedIDs: Set<String> { Set(nodes.map(\.id)) }

    public init(ids: [String], snapshot: WorkspaceSnapshot) throws {
        let selected = Set(ids)
        guard !selected.isEmpty else { throw WorkspaceError.invalid("Select items to remove.") }

        let index = WorkspaceIndex(snapshot)
        guard selected.allSatisfy({ index.node($0) != nil }) else {
            throw WorkspaceError.invalid("The selection changed. Select the items again.")
        }
        selectedIDs = selected
        roots = snapshot.nodes.filter { node in
            guard selected.contains(node.id) else { return false }
            let hasSelectedAncestor = index.ancestors(of: node.id).contains { ancestor in
                selected.contains(ancestor.id)
            }
            return !hasSelectedAncestor
        }

        var removed = Set<String>()
        var pending = roots.map(\.id)
        while let id = pending.popLast() {
            guard removed.insert(id).inserted else { continue }
            pending.append(contentsOf: index.children(of: id).map(\.id))
        }
        // Keep snapshot order for the confirmation and undo record.
        nodes = snapshot.nodes.filter { removed.contains($0.id) }
        filePaths = try Self.trashPaths(for: roots, index: index)
    }

    private static func trashPaths(for roots: [ResourceNode], index: WorkspaceIndex) throws
        -> [String]
    {
        var paths = Set<String>()
        for node in roots {
            let path: String
            switch node.content {
            case .artifact(let value), .textFile(let value, _), .project(let value),
                .directory(let value):
                path = value
            default:
                continue
            }
            guard node.remoteFileSource == nil else {
                throw WorkspaceError.invalid(
                    "Remote Trash is not supported yet. Deselect the remote files before removing this group."
                )
            }
            let machine = index.ancestors(of: node.id).last { $0.content.kind == .machine }
            if let machine, !machine.content.isLocalMachine {
                throw WorkspaceError.invalid(
                    "Remote Trash is not supported yet. Deselect the remote files before removing this group."
                )
            }
            paths.insert(URL(fileURLWithPath: path).standardizedFileURL.path)
        }

        // Separate tree projections may refer to the same disk item or its descendants.
        let ordered = paths.sorted { first, second in
            first.count == second.count ? first < second : first.count < second.count
        }
        var topLevel: [String] = []
        for path in ordered {
            let coveredByParent = topLevel.contains { parent in
                path.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/")
            }
            guard !coveredByParent else { continue }
            topLevel.append(path)
        }
        return topLevel
    }
}
