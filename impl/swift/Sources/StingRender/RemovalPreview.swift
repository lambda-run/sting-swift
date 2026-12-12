import Foundation
import OneShotUI
import StingProtocol

/// The removal review uses the same file-tree control as other resource lists.
public struct RemovalPreview: Sendable {
    public var tree: UIVirtualTree
    public let consequence: String
    public init(_ prompt: RemovalPrompt) {
        let nodes = Dictionary(uniqueKeysWithValues: prompt.resources.map { ($0.id, $0) })
        let children = Dictionary(grouping: prompt.resources, by: { $0.parentID ?? "" })
        var seen = Set<String>()
        func item(_ id: String, depth: Int) -> UIVirtualTree.Node? {
            guard depth < 128, seen.insert(id).inserted, let node = nodes[id] else { return nil }
            let descendants = (children[id] ?? []).compactMap { item($0.id, depth: depth + 1) }
            let path: String?
            switch node.content {
            case .artifact(let p), .textFile(let p, _), .directory(let p), .project(let p): path = p
            case .machine(let host): path = host.isLocal ? nil : host.rawValue
            default: path = nil
            }
            let label = depth == 0 ? path.map { node.title + " — " + $0 } ?? node.title : node.title
            return .init(id, label, icon: IconName(kind: node.content.kind),
                children: descendants.isEmpty ? nil : descendants)
        }
        tree = UIVirtualTree(nodes: prompt.rootIDs.compactMap { item($0, depth: 0) },
            lines: true, ariaLabel: "Items to remove")
        consequence = prompt.consequence
    }
    public mutating func draw(in rect: Rect, at time: Double, into list: inout DisplayList) {
        let lines = MarkdownRenderer.wrap(consequence, width: max(1, rect.width), size: 12)
        let noteHeight = Double(lines.count) * 18
        let height = min(tree.totalHeight, max(28, rect.height - noteHeight - 16))
        let viewport = Rect(rect.x, rect.y, rect.width, height)
        tree.prepare(in: viewport, viewport: viewport, at: time, reducedMotion: true)
        let firstHit = list.hits.count
        tree.draw(id: "removal", into: &list)
        if let first = tree.document.entries.first, let row = tree.rect(for: first.id) {
            UIControls.scrollIndicator(in: viewport, contentHeight: tree.totalHeight,
                scroll: viewport.y - row.y, into: &list)
        }
        for index in firstHit..<list.hits.count where list.hits[index].accessibility.role == .tree {
            list.hits[index].accessibility.help = "Review the items. Use arrow keys to expand folders and inspect their contents."
        }
        for (index, line) in lines.enumerated() {
            list.text(line, rect.x, viewport.y + viewport.height + 16 + Double(index) * 18,
                rect.width, size: 12, ink: .muted)
        }
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        tree.activate(value, prefix: "removal", at: time)
    }
    public mutating func scroll(_ delta: Double, at time: Double) {
        _ = tree.scrollResult(by: delta, at: time)
    }
    public mutating func key(_ key: UIVirtualTree.Key, at time: Double) {
        guard let id = tree.tabStopID else { return }
        _ = tree.key(key, focused: tree.rowID(id, prefix: "removal"), prefix: "removal", at: time)
        _ = tree.takeEffects()
    }
}
