import Foundation

/// Resolve a resource's discussion without treating the resource itself as a chat.
/// Message-first conversations saved by older versions remain valid destinations.
public enum ConversationDestination {
    public static func existing(
        for sourceID: String, snapshot: WorkspaceSnapshot, index supplied: WorkspaceIndex? = nil
    ) -> String? {
        let index = supplied ?? WorkspaceIndex(snapshot)
        if let root = SessionIdentity.root(for: sourceID, snapshot: snapshot, index: index) {
            return root
        }
        return index.children(of: sourceID).filter {
            $0.content == .conversation
                || ($0.isChatMessage && $0.actionCall == nil)
        }.max { $0.createdAt < $1.createdAt }?.id
    }

    public static func queueRoot(
        for message: QueuedMessage, snapshot: WorkspaceSnapshot, index supplied: WorkspaceIndex? = nil
    ) -> String {
        let index = supplied ?? WorkspaceIndex(snapshot)
        if let root = SessionIdentity.root(for: message.parentID, snapshot: snapshot, index: index) {
            return root
        }
        if let result = message.resultID,
            let root = SessionIdentity.root(for: result, snapshot: snapshot, index: index) {
            return root
        }
        return existing(for: message.parentID, snapshot: snapshot, index: index) ?? message.parentID
    }

    /// An accepted message can reveal its empty chat before a model reply exists.
    public static func presentation(
        for message: QueuedMessage, snapshot: WorkspaceSnapshot, index supplied: WorkspaceIndex? = nil
    ) -> String? {
        guard message.action != .subtask else { return nil }
        let index = supplied ?? WorkspaceIndex(snapshot)
        if let result = message.resultID,
            let root = SessionIdentity.root(for: result, snapshot: snapshot, index: index) {
            return root
        }
        return existing(for: message.parentID, snapshot: snapshot, index: index)
    }
}
