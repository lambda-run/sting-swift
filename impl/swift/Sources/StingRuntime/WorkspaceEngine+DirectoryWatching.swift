import Foundation
import StingProtocol
import StingProviders

extension WorkspaceEngine {
    struct DirectoryWatch {
        let path: String
        let generation: UUID
        let task: Task<Void, Never>
    }

    private func localDirectoryPath(_ node: ResourceNode) -> String? {
        guard node.remoteFileSource == nil else { return nil }
        switch node.content {
        case .directory(let path), .project(let path): return path
        case .machine where node.content.isLocalMachine: return "/"
        default: return nil
        }
    }

    func watchDirectory(_ node: ResourceNode, refreshInitially: Bool = false) {
        guard let path = localDirectoryPath(node) else { return }
        if directoryWatches[node.id]?.path == path { return }
        directoryWatches.removeValue(forKey: node.id)?.task.cancel()
        let id = node.id, generation = UUID()
        let initialChanges = try? LocalDirectoryChanges.events(at: path)
        let task = Task { [weak self] in
            var initialRefresh = refreshInitially
            var pendingChanges = initialChanges
            while !Task.isCancelled {
                do {
                    let changes = try pendingChanges ?? LocalDirectoryChanges.events(at: path)
                    pendingChanges = nil
                    if initialRefresh {
                        initialRefresh = false
                        await self?.refreshWatchedDirectory(id, generation: generation)
                    }
                    for await _ in changes {
                        // Coalesce editor saves and shell operations into a single listing.
                        try await Task.sleep(for: .milliseconds(120))
                        try Task.checkCancellation()
                        await self?.refreshWatchedDirectory(id, generation: generation)
                    }
                } catch is CancellationError { return }
                catch { /* A replaced or temporarily unavailable directory is rearmed below. */ }
                initialRefresh = true
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        directoryWatches[id] = DirectoryWatch(path: path, generation: generation, task: task)
    }

    private func refreshWatchedDirectory(_ id: String, generation: UUID) async {
        guard directoryWatches[id]?.generation == generation else { return }
        do { try await discover(id) }
        catch {
            let failure = error as NSError
            guard (failure.domain == NSCocoaErrorDomain
                && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(failure.code))
                || (failure.domain == NSPOSIXErrorDomain
                    && failure.code == Int(POSIXErrorCode.ENOENT.rawValue))
            else { return }
            // Keep the shortcut and its chats when the watched root disappears,
            // but clear the vanished disk entries while waiting for it to return.
            try? await mutate {
                guard directoryWatches[id]?.generation == generation,
                    let node = state.node(id) else { return }
                let previous = state.nodes
                reconcileDirectory(node, found: [])
                if state.nodes != previous { await publish() }
            }
        }
    }

    func restoreDirectoryWatches() {
        let index = WorkspaceIndex(state)
        for node in state.nodes where localDirectoryPath(node) != nil {
            // Restore materialized folders and explicit shortcuts. Unopened
            // descendants stay lazy and acquire a watch when first browsed.
            let hasListing = index.children(of: node.id).contains {
                DiscoveryIdentity.isFilesystem($0.id) || DiscoveryIdentity.isFile($0.id)
            }
            let parent = index.node(node.parentID)
            let shortcut = !node.content.isLocalMachine
                && (parent == nil || parent?.content.kind == .workspace
                    || parent?.content.kind == .machine)
            if hasListing || shortcut { watchDirectory(node, refreshInitially: true) }
        }
    }

    func pruneDirectoryWatches() {
        guard !directoryWatches.isEmpty else { return }
        let nodes = Dictionary(state.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, watch) in directoryWatches {
            guard let node = nodes[id], localDirectoryPath(node) != nil else {
                watch.task.cancel()
                directoryWatches[id] = nil
                continue
            }
            watchDirectory(node)
        }
    }
}
