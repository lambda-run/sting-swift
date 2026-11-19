import Foundation
import StingProtocol
import UniformTypeIdentifiers

/// Resolves ordinary opens without creating splits or mutating selection.
public enum ResourceOpenPlan: Equatable, Sendable {
    case reuse(String)
    case initialPane
    case unavailable

    public static func resolve(
        in tree: PaneTree, resourceID: String, view: ResourceViewKind = .automatic,
        active: String, last: String?, preview: Bool, excluding: Set<String> = [],
        index: WorkspaceIndex? = nil
    ) -> Self {
        let candidates = tree.leaves.filter { !excluding.contains($0.id) }
        let ordered =
            candidates.filter { $0.id == active }
            + candidates.filter { $0.id == last && $0.id != active }
            + candidates.filter { $0.id != active && $0.id != last }
        if let existing = ordered.first(where: {
            $0.tabs.contains {
                $0.content == .resource && $0.resourceID == resourceID && $0.view == view
            }
        }) {
            return .reuse(existing.id)
        }
        let available = ordered.filter {
            $0.tabs.count < 128 || (preview && $0.tabs.contains(where: \.isPreview))
        }
        if let index, let node = index.node(resourceID) {
            let requested = Category.of(node, view: view)
            let profiles = Dictionary(uniqueKeysWithValues: available.map { pane in
                let kept = pane.tabs.filter { !$0.isPreview }
                return (pane.id, (kept.isEmpty ? pane.tabs : kept).compactMap {
                    Category.of($0, index: index)
                })
            })
            var best: (id: String, matches: Int, total: Int)?
            for pane in available {
                let categories = profiles[pane.id] ?? []
                let matches = categories.filter { $0 == requested }.count
                guard matches > 0 else { continue }
                if let previous = best {
                    let comparison = matches * previous.total - previous.matches * categories.count
                    if comparison < 0 || (comparison == 0 && matches <= previous.matches) { continue }
                }
                best = (pane.id, matches, categories.count)
            }
            if let best { return .reuse(best.id) }
            // Keep navigation panes available while opening unfamiliar content in a content pane.
            if requested != .tree, let content = available.first(where: {
                $0.tabs.contains { $0.content == .resource }
                    && (profiles[$0.id]?.isEmpty == true
                        || profiles[$0.id]?.contains { $0 != .tree } == true)
            }) {
                return .reuse(content.id)
            }
        }
        if let content = available.first(where: {
            $0.content == .resource || $0.tabs.contains { $0.content == .resource }
        }) {
            return .reuse(content.id)
        }
        if let pane = ordered.first(where: { $0.tabs.count < 128 }) { return .reuse(pane.id) }
        return tree.leaves.isEmpty ? .initialPane : .unavailable
    }

    private enum Category: Equatable {
        case tree, text, chat, image, audio, video, chart, binary

        static func of(_ tab: PaneTab, index: WorkspaceIndex) -> Self? {
            if tab.content == .tree {
                return (tab.navigationMode ?? .tree) == .tree ? .tree : nil
            }
            guard tab.content == .resource, let node = index.node(tab.resourceID) else { return nil }
            return of(node, view: tab.view)
        }

        static func of(_ node: ResourceNode, view: ResourceViewKind) -> Self {
            switch view {
            case .text, .markdown: return .text
            case .image: return .image
            case .chart: return .chart
            case .hex: return .binary
            case .automatic: break
            }
            if ResourceTreeScope.supports(node) { return .tree }
            switch node.content {
            case .conversation, .agent, .message, .process: return .chat
            case .note: return .text
            default: break
            }
            if let path = node.filePath {
                if path.lowercased().hasSuffix(".chart.json") { return .chart }
                switch MediaContent(source: path)?.kind {
                case .image: return .image
                case .audio: return .audio
                case .video: return .video
                default: break
                }
                if case .textFile = node.content { return .text }
                let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
                if UISourcePreview.language(path: path) != "Plain text"
                    || UTType(filenameExtension: ext)?.conforms(to: .text) == true
                    || ["env", "conf", "ini", "log", "csv", "tsv", "sql", "rb", "lock"].contains(ext) {
                    return .text
                }
            }
            return .binary
        }
    }
}
