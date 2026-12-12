import Foundation
import StingProtocol
import StingRender

@MainActor
final class WorkspaceNotebookCoordinator {
    struct Request: Equatable {
        let root: String
        let width: Double
        var lineNumbers = false
    }
    private struct Entry {
        let request: Request
        let preparer: NotebookPreparer
    }
    private var entries: [String: Entry] = [:]
    private var activityState: ActivityViewState?
    private var revision: Int?
    private var svgRevision = -1
    private var invalidated = true
    private var generation = 0
    private var task: Task<Void, Never>?

    func invalidate() { invalidated = true }

    func prepare(
        _ requests: [String: Request], snapshot: WorkspaceSnapshot, index: WorkspaceIndex,
        activityState: ActivityViewState, current: inout [String: Notebook],
        onPrepared: @escaping @MainActor (String, Notebook) -> Void
    ) {
        guard
            invalidated || revision != snapshot.revision || self.activityState != activityState
                || svgRevision != SVGPresentation.shared.revision
                || entries.mapValues(\.request) != requests
        else { return }
        task?.cancel()
        generation += 1
        let generation = generation
        current = current.filter { id, _ in
            requests[id] != nil && requests[id]?.root == entries[id]?.request.root
        }
        entries = Dictionary(
            uniqueKeysWithValues: requests.map { id, request in
                (id, Entry(request: request, preparer: entries[id]?.preparer ?? NotebookPreparer()))
            })
        self.activityState = activityState
        revision = snapshot.revision
        svgRevision = SVGPresentation.shared.revision
        invalidated = false
        let entries = entries
        task = Task { [weak self] in
            for (id, entry) in entries {
                guard !Task.isCancelled else { return }
                guard let node = index.node(entry.request.root) else { continue }
                let notebook = await entry.preparer.prepare(
                    root: node, snapshot: snapshot, index: index, width: entry.request.width,
                    activityState: activityState, lineNumbers: entry.request.lineNumbers)
                guard !Task.isCancelled, self?.generation == generation else { return }
                onPrepared(id, notebook)
            }
        }
    }

    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        entries.removeAll()
        revision = nil
        invalidated = true
    }

    deinit { task?.cancel() }
}
