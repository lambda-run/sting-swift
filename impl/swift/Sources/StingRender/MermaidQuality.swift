import Foundation

extension MermaidDiagram {
    /// Deterministic geometry checks, independent of whether the GPU accepts
    /// the display list. Screenshots remain necessary for typography and taste.
    public var layoutProblems: [String] {
        var problems: [String] = []
        if geometry.detachedLabels > 0 {
            problems.append("Detached edge labels: \(geometry.detachedLabels)")
        }
        let nodes = geometry.nodes.sorted { $0.key < $1.key }
        for i in nodes.indices {
            let a = nodes[i]
            if !a.value.width.isFinite || !a.value.height.isFinite {
                problems.append("Non-finite node: " + a.key)
            }
            for j in nodes.indices where j > i {
                if Self.intersects(a.value, nodes[j].value) {
                    problems.append("Overlapping nodes: " + a.key + " / " + nodes[j].key)
                }
            }
        }
        for route in geometry.routes {
            for (id, r) in nodes where id != route.from && id != route.to {
                if (1..<route.points.count).contains(where: {
                    Self.crosses(route.points[$0 - 1], route.points[$0], r)
                }) {
                    problems.append("Edge " + route.from + " → " + route.to + " crosses node " + id)
                }
            }
        }
        for (i, label) in geometry.labels.enumerated() {
            for (id, r) in nodes where Self.intersects(label, r) {
                problems.append("Edge label overlaps node " + id)
            }
            for j in geometry.labels.indices where j > i {
                if Self.intersects(label, geometry.labels[j]) {
                    problems.append("Overlapping edge labels")
                }
            }
        }
        for text in geometry.text {
            if text.rect.x < -0.01 || text.rect.y < -0.01
                || text.rect.x + text.rect.width > width + 0.01
                || text.rect.y + text.rect.height > height + 0.01
            {
                problems.append("Text outside diagram: " + text.text)
            }
            if text.size < 11 { problems.append("Unreadable text: " + text.text) }
        }
        return problems
    }
}
