import OneShotUIAppKit
import AppKit
import StingRender

/// Owns visible reader preparations. A resize may retain same-source rows while
/// the serial worker measures its latest width; changed sources never reuse them.
@MainActor package final class DocumentPreviewController {
    package typealias Loader = @Sendable (String, Double) async -> MarkdownRenderer.Prepared?
    private struct Key: Equatable {
        var source: String
        var width: Double
        var svgRevision: Int = SVGPresentation.shared.revision
    }
    private struct Entry {
        var key: Key
        var generation = UUID()
        var prepared: MarkdownRenderer.Prepared?
        var task: Task<Void, Never>?
    }
    private let load: Loader
    private var entries: [String: Entry] = [:]
    private weak var ownerWindow: NSWindow?
    private var observation: WindowCloseObservation?
    private var closed = false
    package var pendingCount: Int { entries.values.filter { $0.task != nil }.count }
    package var prepared: [String: MarkdownRenderer.Prepared] {
        entries.compactMapValues(\.prepared)
    }
    package init(loader: Loader? = nil) {
        let preparer = DocumentPreparer()
        load = loader ?? { source, width in await preparer.prepare(source: source, width: width) }
    }
    package func reopen() { closed = false }
    package func close() {
        closed = true
        observation = nil
        cancelAll()
    }
    private func cancelAll() {
        for entry in entries.values { entry.task?.cancel() }
        entries.removeAll()
    }
    package func update(_ frame: inout DisplayList, in parent: NSView) {
        let requests = frame.documentPreparations ?? []
        frame.documentPreparations = nil
        // Finite preparation may finish while another app covers an ordered
        // reader. Hide/close and disappearing pane requests still cancel it.
        guard let window = parent.window, window.isVisible else {
            cancelAll()
            return
        }
        if ownerWindow !== window {
            cancelAll()
            ownerWindow = window
            closed = false
            observation = WindowCloseObservation(window) { [weak self] in self?.close() }
        }
        guard !closed else { return }
        let starts = Set(requests.map(\.anchor))
        var clips = DisplayClipStack(viewport: Rect(0, 0, frame.width, frame.height))
        var visible: [Int: Rect] = [:]
        if !starts.isEmpty {
            for (index, command) in frame.commands.enumerated() {
                if starts.contains(index) { visible[index] = clips.current }
                clips.consume(command)
            }
        }
        var active: [String: DocumentPreparationRegion] = [:]
        for request in requests {
            let viewport = request.viewport.clipped(to: visible[request.anchor] ?? Rect(0, 0, 0, 0))
            if viewport.width > 0, viewport.height > 0, request.width.isFinite, request.width > 0 {
                active[request.id] = request
            }
        }
        for id in Array(entries.keys) where active[id] == nil {
            entries.removeValue(forKey: id)?.task?.cancel()
        }
        for (id, request) in active {
            let key = Key(source: request.source, width: request.width)
            if let entry = entries[id], entry.key == key,
                entry.prepared?.width == key.width || entry.task != nil
            {
                continue
            }
            let previous = entries[id]?.prepared
            entries[id]?.task?.cancel()
            var entry = Entry(key: key, prepared: previous?.source == key.source ? previous : nil)
            let generation = entry.generation, loader = load
            entry.task = Task { [weak self, weak parent] in
                let result = await loader(key.source, key.width)
                guard !Task.isCancelled, let self, !self.closed,
                    self.entries[id]?.generation == generation
                else { return }
                guard let parent, parent.window?.isVisible == true else {
                    self.entries.removeValue(forKey: id)
                    return
                }
                guard let result, result.source == key.source, result.width == key.width else {
                    self.entries[id]?.task = nil
                    return
                }
                self.entries[id]?.prepared = result
                self.entries[id]?.task = nil
                parent.needsDisplay = true
            }
            entries[id] = entry
        }
    }
}
