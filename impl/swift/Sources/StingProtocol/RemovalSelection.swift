import Foundation

extension NodeContent {
    var removalPath: String? {
        switch self {
        case .artifact(let path), .textFile(let path, _), .project(let path), .directory(let path): path
        default: nil
        }
    }
}

/// One deletion plan is used for the confirmation and the runtime mutation.
/// Selected descendants are covered by their selected ancestor, never counted twice.
public struct RemovalSelection:Sendable {
    public let selectedIDs:Set<String>
    public let roots:[ResourceNode]
    public let nodes:[ResourceNode]
    public let filePaths:[String]
    public var removedIDs:Set<String> { Set(nodes.map(\.id)) }
    public init(ids:[String],snapshot:WorkspaceSnapshot) throws {
        let selected=Set(ids),index=WorkspaceIndex(snapshot)
        guard !selected.isEmpty else { throw WorkspaceError.invalid("Select items to remove.") }
        for id in selected where index.node(id)==nil { throw WorkspaceError.invalid("The selection changed. Select the items again.") }
        selectedIDs=selected
        roots=snapshot.nodes.filter { selected.contains($0.id) && !index.ancestors(of:$0.id).contains(where:{selected.contains($0.id)}) }
        var removed=Set<String>(),pending=roots.map(\.id)
        while let id=pending.popLast() {
            if removed.insert(id).inserted { pending.append(contentsOf:index.children(of:id).map(\.id)) }
        }
        nodes=snapshot.nodes.filter { removed.contains($0.id) }
        var paths=Set<String>()
        for node in roots {
            guard let path = node.content.removalPath else { continue }
            if let machine=index.ancestors(of:node.id).last(where:{$0.content.kind == .machine}),!machine.content.isLocalMachine {
                throw WorkspaceError.invalid("Remote Trash is not supported yet. Deselect the remote files before removing this group.")
            }
            paths.insert(URL(fileURLWithPath:path).standardizedFileURL.path)
        }
        // Separate tree projections may refer to the same disk item or its descendants.
        let ordered=paths.sorted { $0.count==$1.count ? $0<$1:$0.count<$1.count }
        var topLevel:[String]=[]
        for path in ordered where !topLevel.contains(where:{path.hasPrefix($0.hasSuffix("/") ? $0:$0+"/")}) { topLevel.append(path) }
        filePaths=topLevel
    }
}
