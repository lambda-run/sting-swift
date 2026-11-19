import Foundation

public enum ChatAttachmentOwnership {
    /// Repair only legacy clipboard imports with one unambiguous chat owner.
    /// Shared references and user-imported workspace files keep their current parent.
    public static func repair(_ snapshot: inout WorkspaceSnapshot) {
        let index = WorkspaceIndex(snapshot)
        var owners: [String: Set<String>] = [:]
        for message in snapshot.nodes where message.isChatMessage {
            guard let root = SessionIdentity.root(for: message.id, snapshot: snapshot, index: index)
            else { continue }
            for id in message.contextIDs ?? [] { owners[id, default: []].insert(root) }
        }
        for i in snapshot.nodes.indices {
            let node = snapshot.nodes[i]
            guard node.parentID == snapshot.primaryWorkspace?.id,
                case .artifact(let path) = node.content, path.contains("/clipboard/"),
                let chats = owners[node.id], chats.count == 1, let chat = chats.first
            else { continue }
            let folder: String
            if let existing = ResourceRole.chatMedia.resource(in: snapshot, parentID: chat) {
                folder = existing.id
            } else {
                var new = ResourceNode(
                    parentID: chat, title: ResourceRole.chatMedia.initialTitle, content: .folder)
                new.role = .chatMedia
                folder = new.id
                snapshot.nodes.append(new)
            }
            snapshot.nodes[i].parentID = folder
        }
    }
}
