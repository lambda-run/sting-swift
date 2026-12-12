import Foundation
import CoreText
import OneShotUI

extension MermaidDiagram {
    struct GraphPlacement {
        var nodes: [String: Rect] = [:], groups: [String: Rect] = [:]
        var width = 0.0, height = 0.0
        mutating func translate(_ x: Double, _ y: Double) {
            for key in nodes.keys {
                nodes[key]!.x += x
                nodes[key]!.y += y
            }
            for key in groups.keys {
                groups[key]!.x += x
                groups[key]!.y += y
            }
        }
    }
    static func measuredWidth(_ text: String, size: Double) -> Double {
        CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(
                TextTypography.attributed([StyledTextRun(text, .text)], size: size)), nil, nil, nil)
    }
    static func nodeSize(_ node: Node) -> (Double, Double) {
        if node.shape == .terminal || node.shape == .end { return (24, 24) }
        if node.shape == .bar { return (100, 12) }
        let font = node.style.fontSize
        let maxText = node.shape == .diamond ? 140.0 : (node.compartments ? 224 : 200)
        let natural =
            node.label.components(separatedBy: "\n").map { measuredWidth($0, size: font) }.max()
            ?? 0
        let textWidth = min(maxText, max(90, natural))
        let rows = node.label.components(separatedBy: "\n").flatMap {
            TextTypography.chunks($0, width: textWidth, size: font, mono: false)
        }.count
        var w = max(140, textWidth + 40), h = max(60, Double(rows) * font * 1.5 + 28)
        if node.shape == .diamond {
            w = textWidth * 1.65 + 44
            h = max(82, (Double(rows) * font * 1.5 + 20) / 0.56)
        }
        if node.shape == .circle || node.shape == .doubleCircle {
            w = max(w, h)
            h = w
        }
        if node.shape == .cylinder { h += 18 }
        if node.compartments { h += 14 }
        return (ceil(w), ceil(h))
    }
    static func groupHeaderHeight(_ title: String, width: Double) -> Double {
        let rows = title.components(separatedBy: "\n").flatMap {
            TextTypography.chunks($0, width: max(1, width - 24), size: 13, mono: false)
        }.count
        return max(48, Double(rows) * 19.5 + 20)
    }
    static func descendant(_ endpoint: String, of container: String, graph: Graph) -> Bool {
        if endpoint == container { return true }
        var parent =
            graph.nodes.first { $0.id == endpoint }?.group ?? graph.groups[endpoint]?.parent
        var visited = Set<String>()
        while let id = parent, visited.insert(id).inserted {
            if id == container { return true }
            parent = graph.groups[id]?.parent
        }
        return false
    }
    static func directEntity(_ endpoint: String, parent: String?, graph: Graph) -> String? {
        if graph.groups[endpoint] != nil {
            var id = endpoint
            for _ in 0..<18 {
                let next = graph.groups[id]?.parent
                if next == parent { return id }
                guard let next else { return nil }
                id = next
            }
            return nil
        }
        guard let node = graph.nodes.first(where: { $0.id == endpoint }) else { return nil }
        if node.group == parent { return endpoint }
        guard var id = node.group else { return nil }
        for _ in 0..<18 {
            let next = graph.groups[id]?.parent
            if next == parent { return id }
            guard let next else { return nil }
            id = next
        }
        return nil
    }
    static func placeGraph(
        _ graph: Graph, parent: String? = nil, inheritedDirection: String? = nil, depth: Int = 0
    ) throws -> GraphPlacement {
        guard depth <= 16 else { throw Failure(message: "Diagram nesting exceeds 16 levels.") }
        let ids =
            graph.nodes.filter { $0.group == parent }.map(\.id)
            + graph.groups.keys.filter { graph.groups[$0]?.parent == parent }.sorted()
        guard ids.count <= 100 else { throw Failure(message: "Too many diagram objects.") }
        let direction =
            parent.flatMap { graph.groups[$0]?.direction } ?? inheritedDirection ?? graph.direction
        let horizontal = ["LR", "RL"].contains(direction),
            reverse = ["RL", "BT"].contains(direction)
        var children: [String: GraphPlacement] = [:], sizes: [String: (Double, Double)] = [:]
        for id in ids {
            if graph.groups[id] != nil {
                let child = try placeGraph(
                    graph, parent: id, inheritedDirection: direction, depth: depth + 1)
                children[id] = child
                sizes[id] = (max(180, child.width), max(96, child.height))
            } else if let node = graph.nodes.first(where: { $0.id == id }) {
                sizes[id] = nodeSize(node)
            }
        }
        let pairs = graph.edges.compactMap { edge -> (String, String)? in
            guard let a = directEntity(edge.from, parent: parent, graph: graph),
                let b = directEntity(edge.to, parent: parent, graph: graph), a != b
            else { return nil }
            return (a, b)
        }
        var visited = Set<String>(), active = Set<String>(), order: [String] = [], back = Set<Int>()
        func visit(_ id: String) {
            guard visited.insert(id).inserted else { return }
            active.insert(id)
            for (i, pair) in pairs.enumerated() where pair.0 == id {
                if active.contains(pair.1) { back.insert(i) } else { visit(pair.1) }
            }
            active.remove(id)
            order.append(id)
        }
        for id in ids { visit(id) }
        var ranks = Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) })
        for id in order.reversed() {
            for (i, pair) in pairs.enumerated() where pair.0 == id && !back.contains(i) {
                ranks[pair.1] = max(ranks[pair.1] ?? 0, (ranks[id] ?? 0) + 1)
            }
        }
        let maxRank = ranks.values.max() ?? 0
        var layers = (0...maxRank).map { level in ids.filter { ranks[$0] == level } }
        // Stable barycentric sweeps reduce crossings without changing topology.
        for sweep in 0..<6 {
            let levels =
                sweep.isMultiple(of: 2)
                ? Array(1...max(1, maxRank)) : Array((0..<maxRank).reversed())
            for level in levels where level < layers.count {
                var locations: [String: Double] = [:]
                for row in layers { for (i, id) in row.enumerated() { locations[id] = Double(i) } }
                let original = Dictionary(
                    uniqueKeysWithValues: layers[level].enumerated().map { ($0.element, $0.offset) }
                )
                func score(_ id: String) -> Double {
                    let linked = pairs.compactMap { pair -> String? in
                        sweep.isMultiple(of: 2)
                            ? (pair.1 == id ? pair.0 : nil) : (pair.0 == id ? pair.1 : nil)
                    }
                    let values = linked.compactMap { locations[$0] }
                    return values.isEmpty
                        ? Double(original[id] ?? 0) : values.reduce(0, +) / Double(values.count)
                }
                layers[level].sort {
                    let a = score($0), b = score($1)
                    return a == b ? (original[$0] ?? 0) < (original[$1] ?? 0) : a < b
                }
            }
        }
        let edgeLabels = graph.edges.filter { edge in
            guard let a = directEntity(edge.from, parent: parent, graph: graph),
                let b = directEntity(edge.to, parent: parent, graph: graph)
            else { return false }
            return a != b
        }.map(\.label)
        let labelWidth = edgeLabels.map { min(180, measuredWidth($0, size: 12) + 16) }.max() ?? 0
        let labelHeight =
            edgeLabels.map { label in
                Double(
                    label.components(separatedBy: "\n").flatMap {
                        TextTypography.chunks($0, width: 164, size: 12, mono: false)
                    }.count) * 18 + 10
            }.max() ?? 0
        let pad = parent == nil ? 42.0 : max(26, labelWidth * 0.4), top = parent == nil ? 42.0 : 54
        let gap = horizontal ? max(100, labelWidth + 48) : max(100, labelHeight + 44),
            crossGap = 60.0
        let primary = layers.map { row in
            row.map { horizontal ? sizes[$0]!.0 : sizes[$0]!.1 }.max() ?? 0
        }
        let breadth =
            layers.map { row in
                row.reduce(0.0) { $0 + (horizontal ? sizes[$1]!.1 : sizes[$1]!.0) } + Double(
                    max(0, row.count - 1)) * crossGap
            }.max() ?? 0
        let length = primary.reduce(0, +) + Double(maxRank) * gap
        var result = GraphPlacement(
            width: horizontal ? length + pad * 2 : breadth + pad * 2,
            height: horizontal ? breadth + top + pad : length + top + pad)
        if ids.isEmpty {
            result.width = 180
            result.height = 96
        }
        var cursor = horizontal ? pad : top
        for level in 0...maxRank {
            let row = layers[level],
                crossLength =
                    row.reduce(0.0) { $0 + (horizontal ? sizes[$1]!.1 : sizes[$1]!.0) } + Double(
                        max(0, row.count - 1)) * crossGap
            var cross = (breadth - crossLength) / 2 + (horizontal ? top : pad)
            for id in row {
                let (w, h) = sizes[id]!
                let p =
                    reverse
                    ? (horizontal
                        ? pad + length - (cursor - pad) - w : top + length - (cursor - top) - h)
                    : cursor
                let rect = Rect(
                    horizontal ? p + (primary[level] - w) / 2 : cross,
                    horizontal ? cross : p + (primary[level] - h) / 2, w, h)
                if var child = children[id] {
                    child.translate(rect.x, rect.y)
                    result.nodes.merge(child.nodes) { a, _ in a }
                    result.groups.merge(child.groups) { a, _ in a }
                    result.groups[id] = rect
                } else {
                    result.nodes[id] = rect
                }
                cross += (horizontal ? h : w) + crossGap
            }
            cursor += primary[level] + gap
        }
        if graph.tree, parent == nil, let root = graph.nodes.first {
            var leafY = top
            func center(_ id: String) -> Double {
                let childIDs = graph.edges.filter { $0.from == id }.map(\.to)
                let y: Double
                if childIDs.isEmpty {
                    let h = result.nodes[id]?.height ?? 60
                    y = leafY + h / 2
                    leafY += h + crossGap
                } else {
                    let ys = childIDs.map { center($0) }
                    y = ((ys.first ?? 0) + (ys.last ?? 0)) / 2
                }
                if let h = result.nodes[id]?.height { result.nodes[id]?.y = y - h / 2 }
                return y
            }
            _ = center(root.id)
            result.height = leafY - crossGap + pad
        }
        if let parent, let group = graph.groups[parent] {
            let extra = max(0, groupHeaderHeight(group.title, width: result.width) - top)
            if extra > 0 {
                result.translate(0, extra)
                result.height += extra
            }
        }
        return result
    }
    static func inflated(_ r: Rect, _ d: Double) -> Rect {
        Rect(r.x - d, r.y - d, r.width + d * 2, r.height + d * 2)
    }
    static func crosses(_ a: Point, _ b: Point, _ rect: Rect) -> Bool {
        let e = 0.01
        if abs(a.x - b.x) < e {
            return a.x > rect.x + e && a.x < rect.x + rect.width - e && max(a.y, b.y) > rect.y + e
                && min(a.y, b.y) < rect.y + rect.height - e
        }
        if abs(a.y - b.y) < e {
            return a.y > rect.y + e && a.y < rect.y + rect.height - e && max(a.x, b.x) > rect.x + e
                && min(a.x, b.x) < rect.x + rect.width - e
        }
        return true
    }
    static func intersects(_ a: Rect, _ b: Rect) -> Bool {
        let r = a.clipped(to: b)
        return r.width > 0.1 && r.height > 0.1
    }
    static func compact(_ points: [Point]) -> [Point] {
        var result: [Point] = []
        for point in points {
            if result.last == point { continue }
            if result.count >= 2 {
                let a = result[result.count - 2], b = result.last!
                if (a.x == b.x && b.x == point.x) || (a.y == b.y && b.y == point.y) {
                    result.removeLast()
                }
            }
            result.append(point)
        }
        return result
    }
    static func ports(_ r: Rect) -> [(Point, Point)] {
        let x = r.x + r.width / 2, y = r.y + r.height / 2, d = 20.0
        return [
            (Point(r.x + r.width, y), Point(r.x + r.width + d, y)),
            (Point(x, r.y + r.height), Point(x, r.y + r.height + d)),
            (Point(r.x, y), Point(r.x - d, y)), (Point(x, r.y), Point(x, r.y - d)),
        ]
    }
    static func overlapLength(_ a: Point, _ b: Point, _ c: Point, _ d: Point) -> Double {
        if a.x == b.x, c.x == d.x, abs(a.x - c.x) < 2 {
            return max(0, min(max(a.y, b.y), max(c.y, d.y)) - max(min(a.y, b.y), min(c.y, d.y)))
        }
        if a.y == b.y, c.y == d.y, abs(a.y - c.y) < 2 {
            return max(0, min(max(a.x, b.x), max(c.x, d.x)) - max(min(a.x, b.x), min(c.x, d.x)))
        }
        return 0
    }
    static func properCrossing(_ a: Point, _ b: Point, _ c: Point, _ d: Point) -> Bool {
        if a.x == b.x, c.y == d.y {
            return a.x > min(c.x, d.x) + 0.1 && a.x < max(c.x, d.x) - 0.1
                && c.y > min(a.y, b.y) + 0.1 && c.y < max(a.y, b.y) - 0.1
        }
        if a.y == b.y, c.x == d.x {
            return c.x > min(a.x, b.x) + 0.1 && c.x < max(a.x, b.x) - 0.1
                && a.y > min(c.y, d.y) + 0.1 && a.y < max(c.y, d.y) - 0.1
        }
        return false
    }
    static func route(
        _ edge: Edge, from a: Rect, to b: Rect, obstacles: [Rect], existing: [Route], index: Int
    ) -> [Point] {
        var best: [Point] = [], bestScore = Double.infinity, bestHits = Int.max
        let boxes = obstacles + [a, b]
        let minX = (boxes.map(\.x).min() ?? 0) - 32 - Double(index) * 12,
            maxX = (boxes.map { $0.x + $0.width }.max() ?? 0) + 32 + Double(index) * 12
        let minY = (boxes.map(\.y).min() ?? 0) - 32 - Double(index) * 12,
            maxY = (boxes.map { $0.y + $0.height }.max() ?? 0) + 32 + Double(index) * 12
        let aPorts = ports(a), bPorts = ports(b)
        for (ai, (start, out)) in aPorts.enumerated() {
            for (bi, (end, entry)) in bPorts.enumerated() {
                if edge.from == edge.to, ai == bi { continue }
                let xs = [(out.x + entry.x) / 2, minX, maxX],
                    ys = [(out.y + entry.y) / 2, minY, maxY]
                var middles = [
                    [out, Point(entry.x, out.y), entry], [out, Point(out.x, entry.y), entry],
                ]
                for x in xs { middles.append([out, Point(x, out.y), Point(x, entry.y), entry]) }
                for y in ys { middles.append([out, Point(out.x, y), Point(entry.x, y), entry]) }
                for path in middles {
                    let points = compact([start] + path + [end])
                    var hits = 0, length = 0.0, shared = 0.0
                    for j in 1..<points.count {
                        let p = points[j - 1], q = points[j]
                        length += abs(p.x - q.x) + abs(p.y - q.y)
                        hits += boxes.filter { crosses(p, q, $0) }.count
                        for old in existing where old.from != edge.from || old.to != edge.to {
                            for k in 1..<old.points.count {
                                shared += overlapLength(p, q, old.points[k - 1], old.points[k])
                            }
                        }
                    }
                    let crossings = existing.reduce(0) { count, old in
                        count
                            + (1..<points.count).reduce(0) { subtotal, j in
                                subtotal
                                    + (1..<old.points.count).filter { k in
                                        Self.properCrossing(
                                            points[j - 1], points[j], old.points[k - 1],
                                            old.points[k])
                                    }.count
                            }
                    }
                    let score =
                        Double(hits) * 1_000_000 + length + Double(points.count) * 12 + shared * 8
                        + Double(crossings) * 48
                    if score < bestScore {
                        bestScore = score
                        best = points
                        bestHits = hits
                    }
                }
            }
        }
        if bestHits > 0, edge.from != edge.to {
            // Orthogonal visibility grid fallback, used only when simple routes
            // would run through a node. Geometry bounds cap the search size.
            for (start, out) in aPorts {
                for (end, entry) in bPorts {
                    if let middle = gridRoute(out, entry, boxes: boxes), middle.count < 60 {
                        let points = compact([start] + middle + [end])
                        if (1..<points.count).allSatisfy({ j in
                            !boxes.contains { crosses(points[j - 1], points[j], $0) }
                        }) {
                            return points
                        }
                    }
                }
            }
        }
        return best
    }
    static func gridRoute(_ start: Point, _ end: Point, boxes: [Rect]) -> [Point]? {
        let xs = Array(
            Set([start.x, end.x] + boxes.flatMap { [$0.x - 14, $0.x + $0.width + 14] })
        ).sorted()
        let ys = Array(
            Set([start.y, end.y] + boxes.flatMap { [$0.y - 14, $0.y + $0.height + 14] })
        ).sorted()
        guard xs.count * ys.count <= 60_000, let sx = xs.firstIndex(of: start.x),
            let sy = ys.firstIndex(of: start.y), let ex = xs.firstIndex(of: end.x),
            let ey = ys.firstIndex(of: end.y)
        else { return nil }
        let startID = sy * xs.count + sx, endID = ey * xs.count + ex
        struct Item {
            var id: Int
            var score: Double
        }
        var heap: [Item] = []
        func push(_ item: Item) {
            heap.append(item)
            var i = heap.count - 1
            while i > 0 {
                let p = (i - 1) / 2
                if heap[p].score <= heap[i].score { break }
                heap.swapAt(p, i)
                i = p
            }
        }
        func pop() -> Item? {
            guard !heap.isEmpty else { return nil }
            let first = heap[0], last = heap.removeLast()
            if !heap.isEmpty {
                heap[0] = last
                var i = 0
                while i * 2 + 1 < heap.count {
                    var c = i * 2 + 1
                    if c + 1 < heap.count, heap[c + 1].score < heap[c].score { c += 1 }
                    if heap[i].score <= heap[c].score { break }
                    heap.swapAt(i, c)
                    i = c
                }
            }
            return first
        }
        var costs = [startID: 0.0], previous: [Int: Int] = [:], seen = Set<Int>()
        push(Item(id: startID, score: 0))
        while let item = pop(), seen.count < 60_000 {
            if !seen.insert(item.id).inserted { continue }
            if item.id == endID {
                var ids = [endID], id = endID
                while let p = previous[id] {
                    ids.append(p)
                    id = p
                }
                return ids.reversed().map { Point(xs[$0 % xs.count], ys[$0 / xs.count]) }
            }
            let x = item.id % xs.count, y = item.id / xs.count, p = Point(xs[x], ys[y])
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
            where nx >= 0 && nx < xs.count && ny >= 0 && ny < ys.count {
                let id = ny * xs.count + nx, q = Point(xs[nx], ys[ny])
                if seen.contains(id) || boxes.contains(where: { crosses(p, q, $0) }) { continue }
                let cost = (costs[item.id] ?? 0) + abs(p.x - q.x) + abs(p.y - q.y) + 4
                if cost < (costs[id] ?? .infinity) {
                    costs[id] = cost
                    previous[id] = item.id
                    push(Item(id: id, score: cost + abs(q.x - end.x) + abs(q.y - end.y)))
                }
            }
        }
        return nil
    }
    mutating func polygon(_ points: [Point], fill: Ink, stroke: Ink, weight: Double = 1.2) {
        guard let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return }
        for row in Int(floor(minY))...Int(ceil(maxY)) {
            let y = Double(row) + 0.5
            var xs: [Double] = []
            for i in points.indices {
                let a = points[i], b = points[(i + 1) % points.count]
                if (a.y <= y && b.y > y) || (b.y <= y && a.y > y) {
                    xs.append(a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y))
                }
            }
            xs.sort()
            if xs.count >= 2 {
                for i in stride(from: 0, to: xs.count - 1, by: 2) {
                    line((xs[i], y), (xs[i + 1], y), ink: fill, weight: 1.1)
                }
            }
        }
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            line((a.x, a.y), (b.x, b.y), ink: stroke, weight: weight)
        }
    }
    mutating func drawNode(_ node: Node, in r: Rect) {
        let style = node.style, w = r.width, h = r.height, x = r.x, y = r.y, cx = x + w / 2,
            cy = y + h / 2
        switch node.shape {
        case .terminal, .end:
            elements.append(.ellipse(r, style.stroke))
            if node.shape == .end {
                elements.append(.ellipse(Rect(x + 3, y + 3, w - 6, h - 6), style.fill))
                elements.append(.ellipse(Rect(x + 6, y + 6, w - 12, h - 12), style.stroke))
            }
            return
        case .bar:
            elements.append(
                .styledBox(
                    r, 2,
                    NodeStyle(
                        fill: style.stroke, stroke: style.stroke, text: style.text, lineWidth: 0)))
            return
        case .box, .round, .subroutine:
            elements.append(.styledBox(r, node.shape == .round ? min(24, h / 2) : 6, style))
            if node.shape == .subroutine {
                line((x + 10, y), (x + 10, y + h), ink: style.stroke)
                line((x + w - 10, y), (x + w - 10, y + h), ink: style.stroke)
            }
        case .cylinder:
            elements.append(.ellipse(Rect(x, y + h - 20, w, 20), style.stroke))
            elements.append(
                .ellipse(
                    Rect(
                        x + style.lineWidth, y + h - 20 + style.lineWidth, w - style.lineWidth * 2,
                        20 - style.lineWidth * 2), style.fill))
            var bodyStyle = style
            bodyStyle.lineWidth = 0
            elements.append(.styledBox(Rect(x, y + 10, w, h - 20), 0, bodyStyle))
            elements.append(.ellipse(Rect(x, y, w, 20), style.stroke))
            elements.append(
                .ellipse(
                    Rect(
                        x + style.lineWidth, y + style.lineWidth, w - style.lineWidth * 2,
                        20 - style.lineWidth * 2), style.fill))
            line((x, y + 10), (x, y + h - 10), ink: style.stroke, weight: style.lineWidth)
            line((x + w, y + 10), (x + w, y + h - 10), ink: style.stroke, weight: style.lineWidth)
        case .circle, .doubleCircle:
            elements.append(.ellipse(r, style.stroke))
            elements.append(
                .ellipse(
                    Rect(
                        x + style.lineWidth, y + style.lineWidth, w - style.lineWidth * 2,
                        h - style.lineWidth * 2), style.fill))
            if node.shape == .doubleCircle {
                elements.append(.ellipse(Rect(x + 6, y + 6, w - 12, h - 12), style.stroke))
                elements.append(.ellipse(Rect(x + 7.5, y + 7.5, w - 15, h - 15), style.fill))
            }
        case .diamond:
            polygon(
                [Point(cx, y), Point(x + w, cy), Point(cx, y + h), Point(x, cy)], fill: style.fill,
                stroke: style.stroke, weight: style.lineWidth)
        case .hexagon:
            polygon(
                [
                    Point(x + 20, y), Point(x + w - 20, y), Point(x + w, cy),
                    Point(x + w - 20, y + h), Point(x + 20, y + h), Point(x, cy),
                ], fill: style.fill, stroke: style.stroke, weight: style.lineWidth)
        case .parallelogram:
            polygon(
                [Point(x + 20, y), Point(x + w, y), Point(x + w - 20, y + h), Point(x, y + h)],
                fill: style.fill, stroke: style.stroke, weight: style.lineWidth)
        case .trapezoid:
            polygon(
                [Point(x + 20, y), Point(x + w - 20, y), Point(x + w, y + h), Point(x, y + h)],
                fill: style.fill, stroke: style.stroke, weight: style.lineWidth)
        case .asymmetric:
            polygon(
                [
                    Point(x, y), Point(x + w - 20, y), Point(x + w, cy), Point(x + w - 20, y + h),
                    Point(x, y + h), Point(x + 20, cy),
                ], fill: style.fill, stroke: style.stroke, weight: style.lineWidth)
        }
        var textRect = Rect(x + 20, y + 12, w - 40, h - 24)
        if node.shape == .diamond { textRect = Rect(x + w * 0.2, y + h * 0.22, w * 0.6, h * 0.56) }
        if node.shape == .cylinder {
            textRect.y += 10
            textRect.height -= 10
        }
        if node.compartments {
            let parts = node.label.components(separatedBy: "\n"), header = parts.first ?? "",
                font = style.fontSize
            let headerH =
                Double(
                    TextTypography.chunks(header, width: textRect.width, size: font, mono: false)
                        .count) * font * 1.5 + 10
            text(
                header, in: Rect(textRect.x, y + 8, textRect.width, headerH), size: font,
                ink: style.text)
            line((x, y + headerH + 10), (x + w, y + headerH + 10), ink: style.stroke)
            text(
                parts.dropFirst().joined(separator: "\n"),
                in: Rect(textRect.x, y + headerH + 18, textRect.width, max(0, h - headerH - 26)),
                size: font, ink: style.text)
        } else {
            text(node.label, in: textRect, size: style.fontSize, ink: style.text)
        }
    }
    mutating func layout(_ graph: Graph) throws {
        guard !graph.nodes.isEmpty || !graph.groups.isEmpty else {
            throw Failure(message: "The diagram has no nodes.")
        }
        let placement = try Self.placeGraph(graph)
        width = placement.width
        height = placement.height
        geometry.nodes = placement.nodes
        geometry.groups = placement.groups
        nodeCount = graph.nodes.count
        edgeCount = graph.edges.count
        firstNodeID = graph.nodes.first?.id
        linkTargets = Dictionary(
            uniqueKeysWithValues: graph.nodes.compactMap { node in node.link.map { (node.id, $0) } }
        )
        labels =
            graph.nodes.map(\.label) + graph.groups.values.map(\.title)
            + graph.edges.map(\.label).filter { !$0.isEmpty }
        for (id, r) in placement.groups.sorted(by: {
            $0.value.width * $0.value.height > $1.value.width * $1.value.height
        }) {
            guard let group = graph.groups[id] else { continue }
            var style = group.style
            if style.fill == .panel { style.fill = .raised }
            elements.append(.styledBox(r, 10, style))
            text(
                group.title,
                in: Rect(
                    r.x + 12, r.y + 10, r.width - 24,
                    Self.groupHeaderHeight(group.title, width: r.width) - 20), size: 13,
                ink: style.text)
        }
        for (index, edge) in graph.edges.enumerated() {
            guard let a = placement.nodes[edge.from] ?? placement.groups[edge.from],
                let b = placement.nodes[edge.to] ?? placement.groups[edge.to]
            else { throw Failure(message: "An edge refers to an unknown node or group.") }
            var obstacles = placement.nodes.filter { $0.key != edge.from && $0.key != edge.to }.map
            { Self.inflated($0.value, 8) }
            for (id, r) in placement.groups {
                if !Self.descendant(edge.from, of: id, graph: graph)
                    && !Self.descendant(edge.to, of: id, graph: graph)
                {
                    obstacles.append(Self.inflated(r, 8))
                } else if id != edge.from && id != edge.to {
                    obstacles.append(
                        Rect(
                            r.x + 4, r.y + 4, r.width - 8,
                            Self.groupHeaderHeight(graph.groups[id]!.title, width: r.width) - 8))
                }
            }
            let points = Self.route(
                edge, from: a, to: b, obstacles: obstacles, existing: geometry.routes, index: index)
            geometry.routes.append(Route(from: edge.from, to: edge.to, points: points))
            if edge.weight > 0 {
                let style = graph.edgeStyles[index] ?? graph.edgeStyles[-1]
                for i in 1..<points.count {
                    let p = points[i - 1], q = points[i]
                    arrow(
                        (p.x, p.y), (q.x, q.y), dashed: edge.dashed || style?.dashed == true,
                        head: edge.arrow && i == points.count - 1, tip: edge.tip,
                        ink: style?.stroke ?? .muted, weight: style?.lineWidth ?? edge.weight)
                }
                if edge.startTip != .none, points.count >= 2 {
                    let p = points[1], q = points[0]
                    arrow(
                        (p.x, p.y), (q.x, q.y), head: true, tip: edge.startTip,
                        ink: style?.stroke ?? .muted, drawShaft: false)
                }
            }
        }
        let occupied =
            Array(placement.nodes.values)
            + placement.groups.map {
                Rect(
                    $0.value.x, $0.value.y, $0.value.width,
                    Self.groupHeaderHeight(graph.groups[$0.key]!.title, width: $0.value.width))
            }
        for (index, edge) in graph.edges.enumerated() {
            let points = geometry.routes[index].points
            if !edge.label.isEmpty {
                placeEdgeLabel(edge.label, points: points, occupied: occupied, routeIndex: index)
            }
            for (value, at, start) in [
                (edge.fromCardinality, points.first, true),
                (edge.toCardinality, points.last, false),
            ] where !value.isEmpty {
                guard let point = at else { continue }
                let anchor =
                    points.count > 1 ? (start ? points[1] : points[points.count - 2]) : point
                placeCardinality(value, endpoint: point, toward: anchor, occupied: occupied)
            }
        }
        for node in graph.nodes { if let r = placement.nodes[node.id] { drawNode(node, in: r) } }
        normalizeGeometry()
    }
    mutating func placeCardinality(
        _ value: String, endpoint: Point, toward: Point, occupied: [Rect]
    ) {
        let w = max(22, Self.measuredWidth(value, size: 11) + 10), h = 24.0
        let horizontal = abs(endpoint.x - toward.x) >= abs(endpoint.y - toward.y)
        let forward = horizontal ? toward.x >= endpoint.x : toward.y >= endpoint.y
        var candidates: [Rect] = []
        for along in [5.0, 18, 32] {
            for offset in [5.0, 32, 58] {
                if horizontal {
                    let x = forward ? endpoint.x + along : endpoint.x - w - along
                    candidates += [
                        Rect(x, endpoint.y - h - offset, w, h), Rect(x, endpoint.y + offset, w, h),
                    ]
                } else {
                    let y = forward ? endpoint.y + along : endpoint.y - h - along
                    candidates += [
                        Rect(endpoint.x + offset, y, w, h), Rect(endpoint.x - w - offset, y, w, h),
                    ]
                }
            }
        }
        let r =
            candidates.first { candidate in
                !(occupied + geometry.labels).contains {
                    Self.intersects(Self.inflated(candidate, 2), $0)
                }
            } ?? candidates.last!
        geometry.labels.append(r)
        elements.append(
            .styledBox(r, 3, NodeStyle(fill: .raised, stroke: .line, text: .text, lineWidth: 0.6)))
        text(value, in: Rect(r.x + 5, r.y + 3, r.width - 10, r.height - 6), size: 11)
    }
    mutating func placeEdgeLabel(
        _ value: String, points: [Point], occupied: [Rect], routeIndex: Int
    ) {
        let w = min(180, max(36, Self.measuredWidth(value, size: 12) + 16))
        let rows = value.components(separatedBy: "\n").flatMap {
            TextTypography.chunks($0, width: w - 16, size: 12, mono: false)
        }.count
        let h = max(26, Double(rows) * 18 + 10)
        var candidates: [Rect] = []
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            for fraction in [0.5, 0.25, 0.75] {
                let x = a.x + (b.x - a.x) * fraction, y = a.y + (b.y - a.y) * fraction
                for offset in [0.0, -h / 2 - 7, h / 2 + 7, -h - 14, h + 14] {
                    if a.x == b.x {
                        candidates.append(Rect(x + 10, y - h / 2 + offset, w, h))
                        candidates.append(Rect(x - w - 10, y - h / 2 + offset, w, h))
                    } else {
                        candidates.append(Rect(x - w / 2, y - h / 2 + offset, w, h))
                    }
                }
            }
        }
        if candidates.isEmpty { candidates = [Rect(0, 0, w, h)] }
        func score(_ r: Rect) -> Double {
            var cost = 0.0
            for box in occupied + geometry.labels where Self.intersects(Self.inflated(r, 4), box) {
                cost += 1_000_000
            }
            for (j, route) in geometry.routes.enumerated() where j != routeIndex {
                for k in 1..<route.points.count
                where Self.crosses(route.points[k - 1], route.points[k], Self.inflated(r, 3)) {
                    cost += 100_000
                }
            }
            if r.x < 0 || r.y < 0 { cost += 100 }
            return cost
        }
        var best = candidates.min { score($0) < score($1) }!
        if score(best) >= 1_000_000 {
            // Dedicated outside label column is preferable to hiding a node.
            geometry.detachedLabels += 1
            best = Rect(width + 24, 42 + Double(geometry.labels.count) * max(34, h + 12), w, h)
            let p = points[points.count / 2]
            line((p.x, p.y), (best.x, best.y + h / 2), dashed: true, ink: .muted.opacity(0.5))
        }
        geometry.labels.append(best)
        elements.append(
            .styledBox(
                best, 4, NodeStyle(fill: .raised, stroke: .line, text: .text, lineWidth: 0.8)))
        text(value, in: Rect(best.x + 8, best.y + 5, best.width - 16, best.height - 10), size: 12)
    }
    mutating func normalizeGeometry() {
        var boxes =
            Array(geometry.nodes.values) + Array(geometry.groups.values) + geometry.labels
            + geometry.text.map(\.rect)
        boxes += geometry.routes.flatMap { $0.points.map { Rect($0.x, $0.y, 1, 1) } }
        let left = min(0, (boxes.map(\.x).min() ?? 0) - 20),
            top = min(0, (boxes.map(\.y).min() ?? 0) - 20)
        let dx = -left, dy = -top
        width = max(width, (boxes.map { $0.x + $0.width }.max() ?? width) + 20) + dx
        height = max(height, (boxes.map { $0.y + $0.height }.max() ?? height) + 20) + dy
        guard dx != 0 || dy != 0 else { return }
        func shift(_ r: Rect) -> Rect { Rect(r.x + dx, r.y + dy, r.width, r.height) }
        for id in geometry.nodes.keys { geometry.nodes[id] = shift(geometry.nodes[id]!) }
        for id in geometry.groups.keys { geometry.groups[id] = shift(geometry.groups[id]!) }
        geometry.labels = geometry.labels.map(shift)
        geometry.activations = geometry.activations.map(shift)
        for id in geometry.lifelines.keys {
            geometry.lifelines[id] = shift(geometry.lifelines[id]!)
        }
        geometry.text = geometry.text.map {
            TextBox(text: $0.text, rect: shift($0.rect), size: $0.size)
        }
        geometry.routes = geometry.routes.map {
            Route(from: $0.from, to: $0.to, points: $0.points.map { Point($0.x + dx, $0.y + dy) })
        }
        elements = elements.map { element in
            switch element {
            case .box(let r, let radius): return .box(shift(r), radius)
            case .styledBox(let r, let radius, let style):
                return .styledBox(shift(r), radius, style)
            case .ellipse(let r, let ink): return .ellipse(shift(r), ink)
            case .line(let x, let y, let a, let b, let ink, let weight):
                return .line(x + dx, y + dy, a + dx, b + dy, ink, weight)
            case .text(let r, let s, let size, let ink): return .text(shift(r), s, size, ink)
            }
        }
    }
}
