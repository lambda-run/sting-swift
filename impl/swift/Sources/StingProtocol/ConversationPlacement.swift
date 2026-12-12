import Foundation

/// New threads belong to the active resource, not to an individual transcript turn.
public enum ConversationPlacement {
    /// An empty tool destination means current context; a workspace ID is explicit root placement.
    public static func parent(
        requestedID: String, context: ActionContext, snapshot: WorkspaceSnapshot
    ) -> String? {
        parent(
            selectedID: requestedID.isEmpty
                ? (context.conversationParentID ?? context.ownerID ?? context.workspaceID)
                : requestedID, snapshot: snapshot)
    }
    public static func parent(selectedID: String?, snapshot: WorkspaceSnapshot) -> String? {
        guard let selected = snapshot.node(selectedID) else { return snapshot.primaryWorkspace?.id }
        if selected.content.kind == .message {
            return SessionIdentity.root(for: selected.id, snapshot: snapshot) ?? selected.id
        }
        return selected.id
    }
}
