import Foundation
import StingProtocol
import UniformTypeIdentifiers

/// Tree browsing follows pane focus history. Explicit opens retain resource affinity.
public enum ResourceOpenPlan: Equatable, Sendable {
    case reuse(String)
    case splitPreview(String)
    case initialPane
    case unavailable

    public static func resolve(
        in tree: PaneTree, resourceID: String, view: ResourceViewKind = .automatic,
        active: String, last: String?, preview: Bool, excluding: Set<String> = [],
        index: WorkspaceIndex? = nil, browsingFrom: String? = nil, focusHistory: [String] = []
    ) -> Self {
        let leaves = tree.leaves
        let requested = index?.node(resourceID).map { Category.of($0, view: view) }
        if let source = browsingFrom {
            guard let index, let node = index.node(resourceID), !ResourceTreeScope.supports(node),
                leaves.contains(where: { $0.id == source }) else { return .unavailable }
            let eligible = leaves.filter { pane in
                pane.id != source && pane.content == .resource && !excluding.contains(pane.id)
                    && ResourceTreeScope.root(for: pane, index: index) == nil
                    && (pane.tabs.count < 128 || pane.tabs.contains { $0.isPreview || ($0.resourceID == resourceID && $0.view == view) })
            }
            for id in focusHistory where eligible.contains(where: { $0.id == id }) { return .reuse(id) }
            if let pane = eligible.first(where: { $0.tabs.isEmpty }) ?? eligible.first { return .reuse(pane.id) }
            return .splitPreview(source)
        }
        let candidates = leaves.filter { !excluding.contains($0.id) }
        let ordered = candidates.filter { $0.id == active }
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
        if let index, let node = index.node(resourceID), let requested {
            let scope = Scope(node, index: index)
            let profiles = Dictionary(uniqueKeysWithValues: available.map { pane in
                let tabs = pane.tabs.compactMap { tab in
                    Category.of(tab, index: index).map { (tab, $0) }
                }
                let kept = tabs.filter { !$0.0.isPreview }
                return (pane.id, kept.isEmpty ? tabs : kept)
            })
            var best: (id: String, affinity: Affinity, matches: Int, total: Int)?
            for pane in available {
                let tabs = profiles[pane.id] ?? []
                let matching = tabs.filter { $0.1 == requested }
                var affinity = matching.compactMap { tab, _ in
                    index.node(tab.resourceID).map { scope.affinity(to: Scope($0, index: index)) }
                }.max() ?? Affinity()
                let visibleMatch = pane.activeTab.map { Category.of($0, index: index) == requested }
                    == true
                if visibleMatch, let activeNode = index.node(pane.resourceID),
                    requested == .terminal
                {
                    affinity = max(affinity, scope.affinity(to: Scope(activeNode, index: index)))
                } else if matching.isEmpty {
                    continue
                }
                let matches = matching.count
                let total = max(1, tabs.count)
                if let previous = best {
                    let comparison = matches * previous.total - previous.matches * total
                    if affinity < previous.affinity
                        || (affinity == previous.affinity
                            && (comparison < 0 || (comparison == 0 && matches <= previous.matches)))
                    { continue }
                }
                best = (pane.id, affinity, matches, total)
            }
            if let best { return .reuse(best.id) }
            // Keep navigation panes available while opening unfamiliar content in a content pane.
            if requested != .tree, let content = available.first(where: {
                $0.tabs.contains { $0.content == .resource }
                    && (profiles[$0.id]?.isEmpty == true
                        || profiles[$0.id]?.contains { $0.1 != .tree } == true)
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
        return leaves.isEmpty ? .initialPane : .unavailable
    }

    private struct Affinity: Comparable {
        var project = false
        var sharedDirectoryDepth = 0

        static func < (lhs: Self, rhs: Self) -> Bool {
            if lhs.project != rhs.project { return rhs.project }
            return lhs.sharedDirectoryDepth < rhs.sharedDirectoryDepth
        }
    }

    private struct Scope {
        let project: String?
        let location: CommandLocation
        let directory: [Substring]

        init(_ node: ResourceNode, index: WorkspaceIndex) {
            project = node.content.kind == .project
                ? node.id : index.ancestors(of: node.id).last { $0.content.kind == .project }?.id
            location = CommandLocation.resolve(
                resourceID: node.id, index: index, localFallback: "")
            let path = node.filePath.map {
                URL(fileURLWithPath: $0).deletingLastPathComponent().path
            } ?? location.directory
            directory = path.hasPrefix("/") ? path.split(separator: "/") : []
        }

        func affinity(to other: Self) -> Affinity {
            guard location.host == other.location.host,
                location.targetID == nil || other.location.targetID == nil
                    || location.targetID == other.location.targetID
            else { return Affinity() }
            let shared = zip(directory, other.directory).prefix { $0.0 == $0.1 }.count
            return Affinity(project: project != nil && project == other.project,
                sharedDirectoryDepth: shared)
        }
    }

    private enum Category: Equatable {
        case tree, text, chat, terminal, image, audio, video, chart, csv, binary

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
            case .csv: return .csv
            case .hex: return .binary
            case .automatic: break
            }
            if ResourceTreeScope.supports(node) { return .tree }
            switch node.content {
            case .conversation, .agent, .message: return .chat
            case .process: return .terminal
            case .note: return .text
            default: break
            }
            if let path = node.filePath {
                if path.lowercased().hasSuffix(".chart.json") { return .chart }
                let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
                if ext == "csv" { return .csv }
                switch MediaContent(source: path)?.kind {
                case .image: return .image
                case .audio: return .audio
                case .video: return .video
                default: break
                }
                if case .textFile = node.content { return .text }
                if UISourcePreview.language(path: path) != "Plain text"
                    || UTType(filenameExtension: ext)?.conforms(to: .text) == true
                    || ["env", "conf", "ini", "log", "tsv", "sql", "rb", "lock"].contains(ext) {
                    return .text
                }
            }
            return .binary
        }
    }
}
