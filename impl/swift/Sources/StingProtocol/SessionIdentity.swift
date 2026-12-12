import Foundation

/// A notebook's identity is independent of its current cell and execution backend.
/// Explicit conversations delimit sessions; older message-first/shell-first trees
/// keep their original root without a destructive storage migration.
public enum SessionIdentity {
    public static func root(
        for id: String, snapshot: WorkspaceSnapshot, index supplied: WorkspaceIndex? = nil
    ) -> String? {
        let index = supplied ?? WorkspaceIndex(snapshot)
        guard let node = index.node(id) else { return nil }
        return root(in: index.ancestors(of: id) + [node])
    }

    package static func root(in chain: [ResourceNode]) -> String? {
        if let conversation = chain.last(where: {
            [.conversation, .agent].contains($0.content.kind)
        }) {
            return conversation.id
        }
        return chain.first(where: {
            ($0.content.kind == .message && $0.actionCall == nil) || $0.content.kind == .process
        })?.id
    }

    public static func shells(for id: String, snapshot: WorkspaceSnapshot) -> [ResourceNode] {
        let index = WorkspaceIndex(snapshot)
        return shells(ownedBy: root(for: id, snapshot: snapshot, index: index), index: index)
    }

    package static func shells(ownedBy root: String?, index: WorkspaceIndex) -> [ResourceNode] {
        guard let root, let node = index.node(root) else { return [] }
        var pending = [node], seen = Set<String>(), result: [ResourceNode] = []
        while let next = pending.popLast(), seen.insert(next.id).inserted {
            // Nested chats own their own execution backends.
            if next.id != root && [.conversation, .agent].contains(next.content.kind) { continue }
            if next.execution?.isSession == true { result.append(next) }
            pending.append(contentsOf: index.children(of: next.id))
        }
        return result.sorted {
            $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
        }
    }
}
