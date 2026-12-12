import Foundation
import OneShotUI

/// Native Mermaid subset. Parsing and measured drawing are bounded and cached
/// with Markdown; no browser, script runtime, remote service, or image decoder.
public struct MermaidDiagram: Sendable {
    public let source: String
    public internal(set) var error: String?
    public internal(set) var width = 320.0, height = 140.0
    public internal(set) var nodeCount = 0, edgeCount = 0
    public internal(set) var labels: [String] = []
    var elements: [Element] = []
    var linkTargets: [String: String] = [:]
    var firstNodeID: String?
    public internal(set) var geometry = Geometry()
    public struct Geometry: Sendable {
        public var nodes: [String: Rect] = [:]
        public var groups: [String: Rect] = [:]
        public var labels: [Rect] = []
        public var routes: [Route] = []
        public var activations: [Rect] = []
        public var lifelines: [String: Rect] = [:]
        public var detachedLabels = 0
        public var text: [TextBox] = []
        public init() {}
    }
    public struct Route: Sendable {
        public var from, to: String
        public var points: [Point]
    }
    public struct Point: Sendable, Equatable {
        public var x, y: Double
        public init(_ x: Double, _ y: Double) {
            self.x = x
            self.y = y
        }
    }
    public struct TextBox: Sendable {
        public var text: String
        public var rect: Rect
        public var size: Double
    }
    public static let minimumPreviewScale = 1.0
    public func previewScale(width: Double) -> Double {
        min(1, max(Self.minimumPreviewScale, max(1, width) / max(1, self.width)))
    }
    public func horizontalOverflow(width: Double) -> Double {
        max(0, self.width * previewScale(width: width) - width)
    }
    public func initialHorizontalOffset(width: Double) -> Double {
        let center = firstNodeID.flatMap { geometry.nodes[$0] }.map { $0.x + $0.width / 2 } ?? 0
        return min(horizontalOverflow(width: width), max(0, center - width / 2))
    }
    enum Element: Sendable {
        case box(Rect, Double)
        case styledBox(Rect, Double, NodeStyle)
        case ellipse(Rect, Ink)
        case line(Double, Double, Double, Double, Ink, Double)
        case text(Rect, String, Double, Ink)
    }
    enum Shape {
        case box, round, diamond, circle, doubleCircle, terminal, end, hexagon, subroutine,
            cylinder, parallelogram, trapezoid, asymmetric, bar
    }
    struct Node {
        var id, label: String
        var shape = Shape.box
        var group: String?
        var style = NodeStyle()
        var classes: [String] = []
        var compartments = false
        var link: String?
    }
    struct NodeStyle: Sendable {
        var fill: Ink = .panel
        var stroke: Ink = .accent
        var text: Ink = .text
        var lineWidth = 1.2
        var fontSize = 13.0
        var dashed = false
    }
    struct Group {
        var title: String
        var parent: String?
        var direction: String?
        var style = NodeStyle()
        var parallel = false
    }
    enum Tip { case arrow, openArrow, circle, triangle, diamond, filledDiamond, cross, none }
    struct Edge {
        var from, to, label: String
        var dashed = false
        var arrow = true
        var tip = Tip.arrow
        var startTip = Tip.none
        var weight = 1.4
        var id: String?
        var fromCardinality = "", toCardinality = ""
    }
    struct Graph {
        var nodes: [Node] = []
        var edges: [Edge] = []
        var direction = "TD"
        var tree = false
        var groups: [String: Group] = [:]
        var classStyles: [String: NodeStyle] = [:]
        var edgeStyles: [Int: NodeStyle] = [:]
    }
    struct Failure: Error { var message: String }
    public init(_ source: String) {
        self.source = source
        do {
            guard source.utf8.count <= 32_768 else {
                throw Failure(message: "Diagram exceeds the 32 KB limit.")
            }
            let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
            let lines = try Self.statements(
                source,
                structuralBraces: trimmed.hasPrefix("classDiagram")
                    || trimmed.hasPrefix("stateDiagram"))
            guard let first = lines.first else { throw Failure(message: "The diagram is empty.") }
            let header = first.split(whereSeparator: \.isWhitespace).map(String.init)
            switch header.first {
            case "flowchart", "graph":
                var graph = Graph()
                graph.direction = header.count > 1 ? header[1] : "TD"
                guard ["TD", "TB", "BT", "LR", "RL"].contains(graph.direction) else {
                    throw Failure(message: "Unknown flowchart direction.")
                }
                try parseFlow(Array(lines.dropFirst()), graph: &graph)
                try layout(graph)
            case "stateDiagram-v2", "stateDiagram":
                var graph = Graph()
                try parseState(Array(lines.dropFirst()), graph: &graph)
                try layout(graph)
            case "classDiagram":
                var graph = Graph()
                try parseClass(Array(lines.dropFirst()), graph: &graph)
                try layout(graph)
            case "mindmap":
                var graph = Graph()
                graph.direction = "LR"
                graph.tree = true
                try parseMindmap(source, graph: &graph)
                try layout(graph)
            case "sequenceDiagram": try sequence(Array(lines.dropFirst()))
            case "pie": try pie(Array(lines.dropFirst()), header: first)
            default:
                throw Failure(
                    message:
                        "This diagram type is not supported by the native renderer yet. View code to read its source."
                )
            }
        } catch let failure as Failure {
            error = failure.message
            elements = []
        } catch {
            self.error =
                "This Mermaid syntax is not supported yet. View code to inspect the source."
            elements = []
        }
    }
    public func previewHeight(width: Double) -> Double {
        guard error == nil else { return 140 }
        return max(100, height * previewScale(width: width) + 16)
    }
    public func draw(in rect: Rect, horizontalOffset: Double? = nil, into list: inout DisplayList) {
        draw(in: rect, content: previewContent(in: rect, horizontalOffset: horizontalOffset), into: &list)
    }

    func previewContent(in rect: Rect, horizontalOffset: Double? = nil) -> Rect {
        let scale = min(previewScale(width: rect.width), rect.height / height)
        let x = rect.x + max(0, (rect.width - width * scale) / 2)
            - min(
                max(0, horizontalOffset ?? initialHorizontalOffset(width: rect.width)),
                max(0, width * scale - rect.width))
        let y = rect.y + max(0, (rect.height - height * scale) / 2)
        return Rect(x, y, width * scale, height * scale)
    }

    func draw(in rect: Rect, content: Rect, into list: inout DisplayList) {
        guard rect.width > 0, rect.height > 0 else { return }
        if let error {
            UIContentState.draw(
                "Couldn’t render diagram", detail: error, kind: .failure, in: rect, into: &list)
            return
        }
        let scale = content.width / width, x = content.x, y = content.y
        func box(_ r: Rect) -> Rect {
            Rect(x + r.x * scale, y + r.y * scale, r.width * scale, r.height * scale)
        }
        list.commands.append(.clip(rect))
        for element in elements {
            switch element {
            case .box(let r, let radius):
                list.commands.append(.rounded(box(r), radius * scale, .panel))
                list.commands.append(
                    .roundedStroke(box(r), radius * scale, max(0.7, scale), .accent))
            case .styledBox(let r, let radius, let style):
                list.commands.append(.rounded(box(r), radius * scale, style.fill))
                if style.lineWidth == 0 { continue }
                if style.dashed {
                    let rr = box(r),
                        corners = [
                            (rr.x, rr.y), (rr.x + rr.width, rr.y),
                            (rr.x + rr.width, rr.y + rr.height), (rr.x, rr.y + rr.height),
                            (rr.x, rr.y),
                        ]
                    for i in 1..<corners.count {
                        let a = corners[i - 1], b = corners[i],
                            length = hypot(b.0 - a.0, b.1 - a.1), steps = max(1, Int(length / 6))
                        for step in 0..<steps where step.isMultiple(of: 2) {
                            let p = Double(step) / Double(steps),
                                q = Double(step + 1) / Double(steps)
                            list.commands.append(
                                .line(
                                    a.0 + (b.0 - a.0) * p, a.1 + (b.1 - a.1) * p,
                                    a.0 + (b.0 - a.0) * q, a.1 + (b.1 - a.1) * q,
                                    max(0.7, style.lineWidth * scale), style.stroke))
                        }
                    }
                } else {
                    list.commands.append(
                        .roundedStroke(
                            box(r), radius * scale, max(0.7, style.lineWidth * scale), style.stroke)
                    )
                }
            case .ellipse(let r, let ink): list.commands.append(.ellipse(box(r), ink))
            case .line(let a, let b, let c, let d, let ink, let weight):
                list.commands.append(
                    .line(
                        x + a * scale, y + b * scale, x + c * scale, y + d * scale,
                        max(0.7, weight * scale), ink))
            case .text(let r, let text, let size, let ink):
                list.commands.append(.centerText(box(r), text, size * scale, ink, false))
            }
        }
        for (id, url) in linkTargets {
            if let r = geometry.nodes[id] {
                let hit = box(r).clipped(to: rect)
                if hit.width > 12, hit.height > 12 {
                    list.hits.append(
                        HitRegion(
                            hit, .openLink, url, accessibility: .init(label: "Open diagram link: " + id)))
                }
            }
        }
        list.commands.append(.unclip)
    }
    static func statements(_ source: String, structuralBraces: Bool = false) throws -> [String] {
        var result: [String] = [], current = "", quote = false, depth = 0, escaped = false,
            comment = false
        let chars = Array(
            source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(
                of: "\r", with: "\n"))
        var i = 0
        func flush() {
            let s = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { result.append(s) }
            current = ""
        }
        while i < chars.count {
            let c = chars[i]
            if comment {
                if c == "\n" {
                    comment = false
                    flush()
                }
                i += 1
                continue
            }
            if !quote, c == "%", i + 1 < chars.count, chars[i + 1] == "%" {
                comment = true
                i += 2
                continue
            }
            if c == "\"", !escaped { quote.toggle() }
            if !quote {
                if structuralBraces, c == "{" {
                    current.append(c)
                    flush()
                    i += 1
                    continue
                }
                if structuralBraces, c == "}" {
                    flush()
                    current = "}"
                    flush()
                    i += 1
                    continue
                }
                if structuralBraces, c == ";" {
                    flush()
                    i += 1
                    continue
                }
                if "[({".contains(c) { depth += 1 }
                if "])}".contains(c) { depth -= 1 }
                // Class/sequence block braces are statement syntax, not labels.
                if c == "\n" || (c == ";" && depth == 0) {
                    flush()
                    i += 1
                    continue
                }
            }
            current.append(c)
            escaped = c == "\\" && !escaped
            if c != "\\" { escaped = false }
            i += 1
            guard result.count <= 512, depth <= 32 else {
                throw Failure(message: "The diagram has too many statements or nested labels.")
            }
        }
        flush()
        guard !quote else { throw Failure(message: "A quoted label is not closed.") }
        return result
    }
    static func label(_ value: String) -> String {
        var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("\""), s.hasSuffix("\""), s.count >= 2 {
            s = String(s.dropFirst().dropLast())
        }
        for tag in ["<br>", "<br/>", "<br />"] { s = s.replacingOccurrences(of: tag, with: "\n") }
        return s.replacingOccurrences(of: "#quot;", with: "\"").replacingOccurrences(
            of: "&quot;", with: "\""
        ).replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
    static func match(_ pattern: String, _ value: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
            let m = re.firstMatch(in: value, range: NSRange(value.startIndex..., in: value))
        else { return nil }
        let ns = value as NSString
        return (1..<m.numberOfRanges).map {
            m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0))
        }
    }
    static func add(
        _ id: String, label: String? = nil, shape: Shape = .box, group: String? = nil,
        to graph: inout Graph
    ) throws {
        if let i = graph.nodes.firstIndex(where: { $0.id == id }) {
            if let label {
                graph.nodes[i].label = label
                graph.nodes[i].shape = shape
            }
            if let group { graph.nodes[i].group = group }
        } else {
            guard graph.nodes.count < 80 else {
                throw Failure(message: "The native renderer supports up to 80 nodes per diagram.")
            }
            graph.nodes.append(Node(id: id, label: label ?? id, shape: shape, group: group))
        }
    }
    static func connect(_ edge: Edge, to graph: inout Graph) throws {
        guard graph.edges.count < 200 else {
            throw Failure(
                message: "The native renderer supports up to 200 connections per diagram.")
        }
        graph.edges.append(edge)
    }
    static func tokens(_ source: String) throws -> [String] {
        var result: [String] = [], i = source.startIndex
        let arrows = [
            "<|--", "--|>", "<-->", "<-.->", "<==>", "o--o", "x--x", "o-->", "x-->", "---->",
            "--->", "----", ":::", "~~~", "-.->", "-->>", "-->", "==>", "===", "---", "--o", "--x",
            "<--", "->>", "->", "..>", "*--", "o--", "--", "==", "-.", "&", "@",
        ]
        while i < source.endIndex {
            if source[i].isWhitespace {
                i = source.index(after: i)
                continue
            }
            if let arrow = arrows.first(where: { source[i...].hasPrefix($0) }) {
                result.append(arrow)
                i = source.index(i, offsetBy: arrow.count)
                continue
            }
            let first = source[i]
            if "[({|\">".contains(first) {
                let closer: Character =
                    first == "["
                    ? "]" : first == "(" ? ")" : first == "{" ? "}" : first == ">" ? "]" : first
                let start = i
                i = source.index(after: i)
                var depth = 1, quote = false
                while i < source.endIndex {
                    let c = source[i]
                    if c == "\"", first != "\"" { quote.toggle() }
                    if !quote {
                        if c == first, first != "|", first != "\"" { depth += 1 }
                        if c == closer {
                            depth -= 1
                            if depth == 0 {
                                i = source.index(after: i)
                                break
                            }
                        }
                    }
                    i = source.index(after: i)
                }
                guard depth == 0 else {
                    throw Failure(message: "A node label or edge label is not closed.")
                }
                result.append(String(source[start..<i]))
                continue
            }
            let start = i
            while i < source.endIndex, !source[i].isWhitespace, !"[({|\">&".contains(source[i]),
                !arrows.contains(where: { source[i...].hasPrefix($0) })
            { i = source.index(after: i) }
            guard start != i else { throw Failure(message: "Unexpected diagram syntax.") }
            result.append(String(source[start..<i]))
        }
        return result
    }
    mutating func parseMindmap(_ source: String, graph: inout Graph) throws {
        var parents: [(indent: Int, id: String)] = []
        for raw in source.components(separatedBy: "\n").dropFirst() {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty || value.hasPrefix("%%") { continue }
            if value.hasPrefix("::") {
                throw Failure(message: "Mind map icon and class directives are not supported yet.")
            }
            let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).reduce(0) {
                $0 + ($1 == "\t" ? 4 : 1)
            }
            while let parent = parents.last, parent.indent >= indent { parents.removeLast() }
            guard !graph.nodes.isEmpty ? !parents.isEmpty : true else {
                throw Failure(message: "A mind map must have one indented root hierarchy.")
            }
            var label = value
            if let match = Self.match(#"^(?:[\w-]+)?\(\((.*)\)\)$"#, value) {
                label = match[0]
            } else if let match = Self.match(#"^(?:[\w-]+)?[\[({](.*)[\])}]$"#, value) {
                label = match[0]
            }
            let id = "mind-\(graph.nodes.count)"
            try Self.add(id, label: Self.label(label), shape: .round, to: &graph)
            if let parent = parents.last {
                try Self.connect(Edge(from: parent.id, to: id, label: "", arrow: false), to: &graph)
            }
            parents.append((indent, id))
        }
    }
    func member(_ text: String, id: String, graph: inout Graph) throws {
        try Self.add(id, to: &graph)
        if let i = graph.nodes.firstIndex(where: { $0.id == id }) {
            graph.nodes[i].label += "\n" + text
        }
    }
    mutating func text(_ value: String, in rect: Rect, size: Double = 13, ink: Ink = .text) {
        let lines = value.components(separatedBy: "\n").flatMap {
            TextTypography.chunks($0, width: max(1, rect.width), size: size, mono: false).map(
                \.text)
        }
        let top = rect.y + max(0, (rect.height - Double(lines.count) * size * 1.5) / 2)
        for (i, line) in lines.enumerated() {
            let r = Rect(rect.x, top + Double(i) * size * 1.5, rect.width, size * 1.5)
            elements.append(.text(r, line, size, ink))
            geometry.text.append(TextBox(text: line, rect: r, size: size))
        }
    }
    mutating func line(
        _ a: (Double, Double), _ b: (Double, Double), dashed: Bool = false, ink: Ink = .muted,
        weight: Double = 1.4
    ) {
        if dashed {
            let distance = hypot(b.0 - a.0, b.1 - a.1), count = max(1, Int(distance / 7))
            for i in 0..<min(1000, count) where i.isMultiple(of: 2) {
                let p = Double(i) / Double(count), q = Double(i + 1) / Double(count)
                elements.append(
                    .line(
                        a.0 + (b.0 - a.0) * p, a.1 + (b.1 - a.1) * p, a.0 + (b.0 - a.0) * q,
                        a.1 + (b.1 - a.1) * q, ink, weight))
            }
        } else {
            elements.append(.line(a.0, a.1, b.0, b.1, ink, weight))
        }
    }
    mutating func arrow(
        _ a: (Double, Double), _ b: (Double, Double), dashed: Bool = false, head: Bool = true,
        tip: Tip = .arrow, ink: Ink = .muted, weight: Double = 1.4, drawShaft: Bool = true
    ) {
        if drawShaft { line(a, b, dashed: dashed, ink: ink, weight: weight) }
        if head {
            let angle = atan2(b.1 - a.1, b.0 - a.0)
            func point(_ back: Double, _ side: Double) -> (Double, Double) {
                (
                    b.0 - back * cos(angle) - side * sin(angle),
                    b.1 - back * sin(angle) + side * cos(angle)
                )
            }
            switch tip {
            case .arrow:
                for i in 0...9 {
                    let span = Double(i) * 0.45
                    line(point(Double(i), -span), point(Double(i), span), ink: ink)
                }
            case .openArrow:
                line(b, point(9, 4), ink: ink)
                line(b, point(9, -4), ink: ink)
            case .circle: elements.append(.ellipse(Rect(b.0 - 4, b.1 - 4, 8, 8), ink))
            case .triangle:
                let left = point(12, 6), right = point(12, -6)
                line(b, left, ink: ink)
                line(left, right, ink: ink)
                line(right, b, ink: ink)
            case .diamond, .filledDiamond:
                let left = point(8, 5), right = point(8, -5), back = point(16, 0)
                line(b, left, ink: ink)
                line(left, back, ink: ink)
                line(back, right, ink: ink)
                line(right, b, ink: ink)
                if tip == .filledDiamond {
                    for i in 1..<16 {
                        let side = 5 * (1 - abs(Double(i) - 8) / 8)
                        line(point(Double(i), -side), point(Double(i), side))
                    }
                }
            case .cross:
                line(point(5, -5), point(-5, 5))
                line(point(5, 5), point(-5, -5))
            case .none: break
            }
        }
    }
    mutating func pie(_ lines: [String], header: String) throws {
        var title = header.range(of: "title ").map { String(header[$0.upperBound...]) } ?? "",
            values: [(String, Double)] = []
        for line in lines {
            if line.hasPrefix("title ") {
                title = String(line.dropFirst(6))
                continue
            }
            guard let m = Self.match(#"^\"([^\"]+)\"\s*:\s*([0-9]+(?:\.[0-9]+)?)$"#, line),
                let number = Double(m[1]), number.isFinite, number > 0
            else {
                throw Failure(message: "Pie slices need a quoted label and a positive number.")
            }
            values.append((m[0], number))
        }
        guard !values.isEmpty, values.count <= 30 else {
            throw Failure(message: "Pie charts need 1–30 positive slices.")
        }
        let total = values.reduce(0) { $0 + $1.1 }
        guard total.isFinite else { throw Failure(message: "Pie values are too large.") }
        nodeCount = values.count
        labels = values.map(\.0)
        width = 520
        let rowHeights = values.map {
            max(
                29.0,
                Double(
                    TextTypography.chunks($0.0 + " (100.0%)", width: 204, size: 12, mono: false)
                        .count) * 18 + 8)
        }
        height = max(300, rowHeights.reduce(0, +) + 90)
        text(title, in: Rect(16, 12, width - 32, 30), size: 17)
        let cx = 138.0, cy = height / 2 + 12, radius = 110.0,
            palette: [Ink] = [.accent, .syntaxString, .syntaxNumber, .muted, .text]
        var angle = -Double.pi / 2, legendY = 62.0
        for (i, value) in values.enumerated() {
            let end = angle + value.1 / total * 2 * Double.pi, color = palette[i % palette.count],
                steps = max(1, Int(ceil((end - angle) * radius * 1.3)))
            for step in 0...steps {
                let a = angle + (end - angle) * Double(step) / Double(steps)
                line(
                    (cx, cy), (cx + cos(a) * radius, cy + sin(a) * radius), ink: color, weight: 1.3)
            }
            elements.append(.ellipse(Rect(280, legendY + 4, 12, 12), color))
            text(
                value.0 + " (" + String(format: "%.1f", value.1 / total * 100) + "%)",
                in: Rect(300, legendY, 204, rowHeights[i] - 4), size: 12)
            legendY += rowHeights[i]
            angle = end
        }
    }
}
