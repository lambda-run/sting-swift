import Foundation

public enum ConversationContinuation {
    /// A selected message chooses a branch. A conversation resumes its newest branch.
    /// Tool records and child shells never become conversational history.
    public static func parent(for id: String, snapshot: WorkspaceSnapshot) -> String {
        let index = WorkspaceIndex(snapshot)
        var current = id
        var visited = Set<String>()
        while visited.insert(current).inserted {
            guard let selected = index.node(current) else { return current }
            if selected.content.kind == .process {
                if let root = SessionIdentity.root(for: current, snapshot: snapshot, index: index),
                    root != current
                {
                    return latestMessage(from: root, index: index)
                }
                if let sessionID = selected.execution?.sessionID, sessionID != current {
                    current = sessionID
                    continue
                }
            }
            if [.conversation, .agent].contains(selected.content.kind)
                || selected.execution?.isSession == true
            {
                return latestMessage(from: current, index: index)
            }
            guard case .message(.user, _) = selected.content else { return current }
            let answers = messages(current, index: index).filter {
                guard case .message(.assistant, _) = $0.content else { return false }
                return $0.status != .running
            }
            guard answers.count == 1 else { return current }
            return answers[0].id
        }
        // Invalid saved execution links must not recurse forever or change the target.
        return id
    }

    private static func messages(_ parent: String, index: WorkspaceIndex) -> [ResourceNode] {
        index.children(of: parent).filter { $0.content.kind == .message && $0.actionCall == nil }
    }

    private static func latestMessage(from root: String, index: WorkspaceIndex) -> String {
        var current = root
        var visited = Set<String>()
        while visited.insert(current).inserted,
            let next = messages(current, index: index).max(by: { $0.createdAt < $1.createdAt })
        {
            current = next.id
        }
        return current
    }
}
