import Foundation
import StingProtocol
import StingProviders

/// Compatibility only: these IDs belonged to the removed prototype seed.
enum LegacyWorkspaceMigration {
    /// Move old automatically discovered shortcuts into their actual filesystem
    /// parents. Preserve attached conversations and remap cached directory references.
    static func relocateAutomaticShortcuts(
        in state: inout WorkspaceSnapshot, home: URL, configuration: LocalBrowsingConfiguration
    ) {
        guard let machine = state.localMachine else { return }
        let searchPaths = Set(configuration.projectSearchDirectories.map {
            configuration.resolve($0, home: home).path
        })
        let roots = Set(LocalFilesProvider.roots(
            home: home, parentID: machine.id, configuration: configuration).map(\.id))
        let original = state
        var paths: [String: String] = [:]
        for node in original.nodes {
            switch node.content {
            case .project(let path):
                if node.id == DiscoveryIdentity.file(path),
                    node.parentID == machine.id || node.parentID == machine.parentID,
                    searchPaths.contains(URL(fileURLWithPath: path).deletingLastPathComponent().path)
                {
                    paths[node.id] = path
                }
            case .directory(let path), .artifact(let path), .textFile(let path, _):
                if roots.contains(node.id)
                    || (DiscoveryIdentity.isFilesystem(node.id)
                        && original.ancestors(of: node.id).contains(where: { roots.contains($0.id) }))
                {
                    paths[node.id] = path
                }
            default: break
            }
        }
        func id(for path: String) -> String {
            path == "/" ? machine.id : DiscoveryIdentity.file(path)
        }
        let mapping = paths.mapValues { id(for: $0) }
        var existing = Set(state.nodes.map(\.id))
        func ensureDirectory(_ path: String) {
            guard path != "/" else { return }
            let nodeID = id(for: path)
            guard !existing.contains(nodeID) else { return }
            let url = URL(fileURLWithPath: path)
            let parent = url.deletingLastPathComponent().path
            ensureDirectory(parent)
            state.nodes.append(ResourceNode(
                id: nodeID, parentID: id(for: parent), title: url.lastPathComponent,
                content: .directory(path: path)))
            existing.insert(nodeID)
        }
        for (oldID, path) in paths where path != "/" {
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
            ensureDirectory(parent)
            if let index = state.nodes.firstIndex(where: { $0.id == oldID }) {
                state.nodes[index].parentID = id(for: parent)
            }
        }
        for index in state.nodes.indices {
            if let parent = state.nodes[index].parentID, let replacement = mapping[parent] {
                state.nodes[index].parentID = replacement
            }
            state.nodes[index].contextIDs = state.nodes[index].contextIDs?.map { mapping[$0] ?? $0 }
        }
        // Prefer an existing real filesystem node when a cached shortcut duplicates it.
        let preferred = Set(state.nodes.filter {
            mapping[$0.id] == nil || mapping[$0.id] == $0.id
        }.map(\.id))
        var merged = Set<String>()
        state.nodes = state.nodes.compactMap { node in
            guard let replacement = mapping[node.id] else { return node }
            guard replacement == node.id || !preferred.contains(replacement),
                merged.insert(replacement).inserted else { return nil }
            var relocated = node
            relocated.id = replacement
            if roots.contains(node.id), let path = paths[node.id] {
                relocated.title = URL(fileURLWithPath: path).lastPathComponent
            }
            return relocated
        }
    }

    @discardableResult
    static func removeDefaultGroups(from state: inout WorkspaceSnapshot) -> Bool {
        let defaults = [
            "processes": "Processes", "chats": "Conversations", "files": "Artifacts",
            "projects": "Projects", "connections": "SSH connections",
        ]
        let groups = state.nodes.filter { node in
            node.content == .folder && defaults[node.id] == node.title
                && state.node(node.parentID)?.content.isLocalMachine == true
        }
        guard !groups.isEmpty else { return false }
        let parents = Dictionary(
            uniqueKeysWithValues: groups.compactMap { node in
                node.parentID.map { (node.id, $0) }
            })
        for index in state.nodes.indices {
            if let parent = state.nodes[index].parentID, let replacement = parents[parent] {
                state.nodes[index].parentID = replacement
            }
            if let context = state.nodes[index].contextIDs {
                var seen = Set<String>()
                state.nodes[index].contextIDs = context.map { parents[$0] ?? $0 }.filter {
                    seen.insert($0).inserted
                }
            }
        }
        state.nodes.removeAll { parents[$0.id] != nil }
        return true
    }
}
