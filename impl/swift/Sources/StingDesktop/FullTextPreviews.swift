import Foundation
import OSLog
import StingProviders
import StingProtocol
import StingRender

/// Keep complete file text on the reading surface, outside workspace snapshots.
@MainActor
final class FullTextPreviews {
    private struct Entry: Sendable {
        enum Load: Sendable {
            case loading(Task<Void, Never>)
            case ready(String)
            case unavailable
        }

        let content: NodeContent
        var load: Load

        var task: Task<Void, Never>? {
            if case .loading(let task) = load { return task }
            return nil
        }

        var text: String? {
            if case .ready(let text) = load { return text }
            return nil
        }
    }
    private static let log = Logger(subsystem: "run.lambda.sting.prototype", category: "preview")
    private var entries: [String: Entry] = [:]
    // A dismissed access request survives navigating away from the preview.
    private var cancelledReads: Set<String> = []

    private struct SyntaxEntry: Sendable {
        let path: String
        let source: String
        let registration: LanguageServerOverride?
        var task: Task<Void, Never>?
        var syntax: SourceSyntax?
    }
    private var syntaxEntries: [String: SyntaxEntry] = [:]
    var syntax: [String: SourceSyntax] { syntaxEntries.compactMapValues(\.syntax) }

    var text: [String: String] { entries.compactMapValues(\.text) }
    var loading: Set<String> { Set(entries.keys.filter { entries[$0]?.task != nil }) }

    func discard(_ ids: Set<String>) {
        for id in ids {
            entries.removeValue(forKey: id)?.task?.cancel()
            syntaxEntries.removeValue(forKey: id)?.task?.cancel()
        }
    }

    func reset() {
        discard(Set(entries.keys).union(syntaxEntries.keys))
        cancelledReads.removeAll()
    }

    func retryUnavailable(_ id: String) {
        cancelledReads.remove(id)
        if case .unavailable? = entries[id]?.load {
            entries.removeValue(forKey: id)
        }
        if let entry = syntaxEntries[id], entry.task == nil, entry.syntax == nil {
            syntaxEntries.removeValue(forKey: id)
        }
    }

    func update(
        _ visible: [(ResourceNode, ResourceViewKind)], store: WorkspaceStore,
        invalidate: @escaping @MainActor () -> Void
    ) {
        var candidates: [String: NodeContent] = [:]
        for (node, view) in visible where node.remoteFileSource == nil
            && node.textPreviewTruncated == true && !store.previewLoading.contains(node.id)
        {
            let kind = view == .automatic ? ResourceViewKind.preferred(for: node) : view
            if kind == .text || kind == .markdown || kind == .csv {
                candidates[node.id] = node.content
            }
        }
        for id in Array(entries.keys) where candidates[id] != entries[id]?.content {
            entries.removeValue(forKey: id)?.task?.cancel()
        }
        for (id, content) in candidates where entries[id] == nil && !cancelledReads.contains(id) {
            let task = Task { [weak self, weak store] in
                guard !Task.isCancelled, let store else { return }
                let load: Entry.Load
                do {
                    let document = try await store.openDocument(id)
                    load = document.map { .ready($0.originalText) } ?? .unavailable
                } catch is CancellationError {
                    guard !Task.isCancelled else { return }
                    self?.cancelledReads.insert(id)
                    load = .unavailable
                } catch {
                    guard !Task.isCancelled else { return }
                    Self.log.debug("Full-text preview unavailable: \(error.localizedDescription, privacy: .private)")
                    load = .unavailable
                }
                guard !Task.isCancelled, let self else { return }
                self.entries[id]?.load = load
                invalidate()
            }
            entries[id] = Entry(content: content, load: .loading(task))
        }
        updateSyntax(visible, store: store, invalidate: invalidate)
    }

    private func updateSyntax(
        _ visible: [(ResourceNode, ResourceViewKind)], store: WorkspaceStore,
        invalidate: @escaping @MainActor () -> Void
    ) {
        var retained: Set<String> = []
        for (node, view) in visible {
            let kind = view == .automatic ? ResourceViewKind.preferred(for: node) : view
            guard kind == .text, node.remoteFileSource == nil, !store.previewLoading.contains(node.id),
                case .textFile(let path, let body) = node.content, path.hasPrefix("/") else { continue }
            let fullText = entries[node.id]?.text
            guard node.textPreviewTruncated != true || fullText != nil else { continue }
            let id = node.id, source = fullText ?? body
            let registration = store.settings.languageServers[(path as NSString).pathExtension.lowercased()]
            retained.insert(id)
            if let entry = syntaxEntries[id], entry.path == path, entry.source == source, entry.registration == registration { continue }
            syntaxEntries[id]?.task?.cancel()
            let workspace = URL(fileURLWithPath: store.workingDirectory)
            let task = Task { [weak self] in
                defer {
                    if !Task.isCancelled { self?.syntaxEntries[id]?.task = nil }
                }
                // Walking the tree should only launch a server for a settled preview.
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                let file = URL(fileURLWithPath: path)
                guard let config = LanguageServerConfiguration.resolve(
                    for: file, workspace: workspace, override: registration, preview: true
                ) else { return }
                let server = EditorLanguageServer(file: file, config: config)
                let tokens = await withTaskCancellationHandler {
                    do {
                        try await server.open(text: source)
                        return try await server.semanticTokens(for: source)
                    } catch { return [] as [EditorSemanticToken] }
                } onCancel: {
                    Task { @MainActor in await server.close() }
                }
                await server.close()
                guard !Task.isCancelled, let self, !tokens.isEmpty else { return }
                syntaxEntries[id]?.syntax = SourceSyntax(semanticTokens: tokens.map { ($0.range, $0.type) })
                invalidate()
            }
            syntaxEntries[id] = SyntaxEntry(path: path, source: source, registration: registration, task: task)
        }
        for id in Array(syntaxEntries.keys) where !retained.contains(id) {
            syntaxEntries.removeValue(forKey: id)?.task?.cancel()
        }
    }

    deinit {
        for entry in entries.values { entry.task?.cancel() }
        for entry in syntaxEntries.values { entry.task?.cancel() }
    }
}
