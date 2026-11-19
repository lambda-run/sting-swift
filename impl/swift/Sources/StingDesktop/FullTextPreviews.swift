import StingProtocol
import StingRender

/// Keep complete file text on the reading surface, outside workspace snapshots.
@MainActor
final class FullTextPreviews {
    private struct Entry: Sendable {
        let content: NodeContent
        var task: Task<Void, Never>?
        var text: String?
    }
    private var entries: [String: Entry] = [:]

    var text: [String: String] { entries.compactMapValues(\.text) }
    var loading: Set<String> { Set(entries.keys.filter { entries[$0]?.task != nil }) }

    func discard(_ ids: Set<String>) {
        for id in ids { entries.removeValue(forKey: id)?.task?.cancel() }
    }

    func reset() { discard(Set(entries.keys)) }

    func update(
        _ visible: [(ResourceNode, ResourceViewKind)], store: WorkspaceStore,
        invalidate: @escaping @MainActor () -> Void
    ) {
        var candidates: [String: NodeContent] = [:]
        for (node, view) in visible where node.remoteFileSource == nil
            && node.textPreviewTruncated == true && !store.previewLoading.contains(node.id)
        {
            let kind = view == .automatic ? ResourceViewKind.preferred(for: node) : view
            if kind == .text || kind == .markdown { candidates[node.id] = node.content }
        }
        for id in Array(entries.keys) where candidates[id] != entries[id]?.content {
            entries.removeValue(forKey: id)?.task?.cancel()
        }
        for (id, content) in candidates where entries[id] == nil {
            let task = Task { [weak self, weak store] in
                guard !Task.isCancelled, let store else { return }
                let document = try? await store.openDocument(id)
                guard !Task.isCancelled, let self else { return }
                self.entries[id]?.text = document?.originalText
                self.entries[id]?.task = nil
                invalidate()
            }
            entries[id] = Entry(content: content, task: task)
        }
    }

    deinit {
        for entry in entries.values { entry.task?.cancel() }
    }
}
