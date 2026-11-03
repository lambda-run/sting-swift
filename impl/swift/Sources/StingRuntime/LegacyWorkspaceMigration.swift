import StingProtocol

/// Compatibility only: these IDs belonged to the removed prototype seed.
enum LegacyWorkspaceMigration {
    @discardableResult
    static func removeDefaultGroups(from state: inout WorkspaceSnapshot) -> Bool {
        let defaults = ["processes": "Processes", "chats": "Conversations", "files": "Artifacts",
                        "projects": "Projects", "connections": "SSH connections"]
        let groups = state.nodes.filter { node in
            node.content == .folder && defaults[node.id] == node.title
                && state.node(node.parentID)?.content.isLocalMachine == true
        }
        guard !groups.isEmpty else { return false }
        let parents = Dictionary(uniqueKeysWithValues: groups.compactMap { node in
            node.parentID.map { (node.id, $0) }
        })
        for index in state.nodes.indices {
            if let parent = state.nodes[index].parentID, let replacement = parents[parent] {
                state.nodes[index].parentID = replacement
            }
            if let context = state.nodes[index].contextIDs {
                var seen = Set<String>()
                state.nodes[index].contextIDs = context.map { parents[$0] ?? $0 }.filter { seen.insert($0).inserted }
            }
        }
        state.nodes.removeAll { parents[$0.id] != nil }
        return true
    }
}
