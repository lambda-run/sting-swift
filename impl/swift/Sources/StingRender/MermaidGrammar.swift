import Foundation
import OneShotUI

extension MermaidDiagram {
    static func style(_ source: String, base: NodeStyle = NodeStyle()) throws -> NodeStyle {
        var result = base
        for property in source.replacingOccurrences(of: "\\,", with: " ").split(separator: ",") {
            let pair = property.split(separator: ":", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard pair.count == 2 else {
                throw Failure(message: "A style needs property:value pairs.")
            }
            switch pair[0] {
            case "fill", "stroke", "color":
                guard let color = color(pair[1]) else {
                    throw Failure(message: "Unsupported color: " + pair[1])
                }
                if pair[0] == "fill" {
                    result.fill = color
                    if !source.contains("color:") {
                        result.text =
                            (color.r * 0.2126 + color.g * 0.7152 + color.b * 0.0722) > 0.55
                            ? .hex(0x111827) : .hex(0xffffff)
                    }
                } else if pair[0] == "stroke" {
                    result.stroke = color
                } else {
                    result.text = color
                }
            case "stroke-dasharray":
                guard !pair[1].split(separator: " ").isEmpty,
                    pair[1].split(separator: " ").allSatisfy({ Double($0) != nil })
                else { throw Failure(message: "Invalid dash pattern.") }
                result.dashed = true
            case "fill-opacity", "stroke-opacity":
                guard let n = Double(pair[1]), (0...1).contains(n) else {
                    throw Failure(message: "Opacity must be between 0 and 1.")
                }
                if pair[0] == "fill-opacity" {
                    result.fill = result.fill.opacity(n)
                } else {
                    result.stroke = result.stroke.opacity(n)
                }
            case "stroke-width":
                guard let n = Double(pair[1].replacingOccurrences(of: "px", with: "")), n >= 0,
                    n <= 10
                else { throw Failure(message: "Invalid stroke width.") }
                result.lineWidth = n
            case "font-size":
                guard let n = Double(pair[1].replacingOccurrences(of: "px", with: "")), n >= 10,
                    n <= 28
                else { throw Failure(message: "Font size must be between 10 and 28.") }
                result.fontSize = n
            default: throw Failure(message: "Unsupported native style property: " + pair[0])
            }
        }
        return result
    }
    static func color(_ text: String) -> Ink? {
        if text == "transparent" { return .panel.opacity(0) }
        let named: [String: Int] = [
            "white": 0xffffff, "black": 0, "red": 0xef4444, "green": 0x228b22, "blue": 0x2563eb,
            "orange": 0xf97316, "yellow": 0xfacc15, "gray": 0x808080, "grey": 0x808080,
            "purple": 0x9333ea, "pink": 0xec4899, "cyan": 0x06b6d4,
        ]
        if let n = named[text.lowercased()] { return .hex(n) }
        guard text.hasPrefix("#") else { return nil }
        var digits = String(text.dropFirst())
        if digits.count == 3 {
            digits = digits.map { String(repeating: String($0), count: 2) }.joined()
        }
        guard digits.count == 6, let n = Int(digits, radix: 16) else { return nil }
        return .hex(n)
    }
    mutating func parseFlow(_ lines: [String], graph: inout Graph) throws {
        var stack: [String] = [], assignments: [String: [String]] = [:]
        for sourceLine in lines {
            let line = sourceLine.trimmingCharacters(in: .whitespaces)
            if let m = Self.match(#"^classDef\s+([\w,-]+)\s+(.+)$"#, line) {
                for name in m[0].split(separator: ",") {
                    graph.classStyles[String(name)] = try Self.style(m[1])
                }
                continue
            }
            if let m = Self.match(#"^class\s+([\w,.-]+)\s+([\w,-]+)$"#, line) {
                for id in m[0].split(separator: ",") {
                    assignments[String(id), default: []] += m[1].split(separator: ",").map(
                        String.init)
                }
                continue
            }
            if let m = Self.match(#"^style\s+([\w.-]+)\s+(.+)$"#, line) {
                if var group = graph.groups[m[0]] {
                    group.style = try Self.style(m[1], base: group.style)
                    graph.groups[m[0]] = group
                } else {
                    try Self.add(m[0], to: &graph)
                    let i = graph.nodes.firstIndex { $0.id == m[0] }!
                    graph.nodes[i].style = try Self.style(m[1], base: graph.nodes[i].style)
                }
                continue
            }
            if let m = Self.match(#"^linkStyle\s+(default|[\d,]+)\s+(.+)$"#, line) {
                let value = try Self.style(m[1])
                if m[0] == "default" {
                    graph.edgeStyles[-1] = value
                } else {
                    for n in m[0].split(separator: ",") {
                        guard let index = Int(n), index < 200 else {
                            throw Failure(message: "Link style index is outside the supported edge range.")
                        }
                        graph.edgeStyles[index] = value
                    }
                }
                continue
            }
            if line.hasPrefix("subgraph ") {
                let parts = try Self.tokens(String(line.dropFirst(9)))
                guard let first = parts.first, stack.count < 16 else {
                    throw Failure(message: "Subgraph nesting exceeds 16 levels.")
                }
                let id = parts.count > 1 ? first : Self.label(first)
                let title =
                    parts.count > 1
                    ? Self.label(
                        String(
                            parts.dropFirst().joined(separator: " ").trimmingCharacters(
                                in: CharacterSet(charactersIn: "[]")))) : Self.label(first)
                guard graph.groups[id] == nil else {
                    throw Failure(message: "Duplicate subgraph: " + id)
                }
                graph.groups[id] = Group(title: title, parent: stack.last)
                // A previous edge may have declared this as an ordinary node.
                graph.nodes.removeAll { $0.id == id }
                stack.append(id)
                continue
            }
            if line == "end" {
                guard !stack.isEmpty else { throw Failure(message: "Unexpected end.") }
                stack.removeLast()
                continue
            }
            if let m = Self.match(#"^direction\s+(TB|TD|BT|LR|RL)$"#, line) {
                if let id = stack.last {
                    graph.groups[id]?.direction = m[0]
                } else {
                    graph.direction = m[0]
                }
                continue
            }
            if let m = Self.match(
                #"^click\s+([\w.-]+)\s+(?:href\s+)?"([^"]+)"(?:\s+"[^"]*")?(?:\s+_blank)?$"#, line)
            {
                guard let url = URL(string: m[1]),
                    ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "")
                else { throw Failure(message: "Diagram links must use http, https, or mailto.") }
                try Self.add(m[0], to: &graph)
                graph.nodes[graph.nodes.firstIndex { $0.id == m[0] }!].link = m[1]
                continue
            }
            if line.hasPrefix("click ") {
                throw Failure(
                    message:
                        "Interactive link and callback directives are not supported in native diagrams."
                )
            }
            let tokens = try Self.tokens(line)
            var cursor = 0
            func node(_ graph: inout Graph) throws -> String {
                guard cursor < tokens.count,
                    Self.match(#"^([\p{L}\p{N}_][\p{L}\p{N}_.-]*)$"#, tokens[cursor]) != nil
                else {
                    throw Failure(
                        message: "Expected a node identifier near: " + String(line.prefix(80)))
                }
                let id = tokens[cursor]
                cursor += 1
                var label: String?, shape = Shape.box
                if cursor < tokens.count, let first = tokens[cursor].first, "[({>".contains(first) {
                    let token = tokens[cursor]
                    cursor += 1
                    let wrappers: [(String, String, Shape)] = [
                        ("(((", ")))", .doubleCircle), ("[[", "]]", .subroutine),
                        ("[(", ")]", .cylinder), ("[/", "/]", .parallelogram),
                        ("[\\", "\\]", .parallelogram), ("[/", "\\]", .trapezoid),
                        ("[\\", "/]", .trapezoid), ("{{", "}}", .hexagon), ("((", "))", .circle),
                        ("([", "])", .round), (">", "]", .asymmetric), ("[", "]", .box),
                        ("(", ")", .round), ("{", "}", .diamond),
                    ]
                    guard
                        let wrapper = wrappers.first(where: {
                            token.hasPrefix($0.0) && token.hasSuffix($0.1)
                        })
                    else { throw Failure(message: "Unclosed node shape.") }
                    label = Self.label(
                        String(token.dropFirst(wrapper.0.count).dropLast(wrapper.1.count)))
                    shape = wrapper.2
                }
                if cursor < tokens.count, tokens[cursor] == "@" {
                    cursor += 1
                    guard cursor < tokens.count, tokens[cursor].hasPrefix("{") else {
                        throw Failure(message: "Expected node metadata.")
                    }
                    let metadata = String(tokens[cursor].dropFirst().dropLast())
                    cursor += 1
                    if let m = Self.match(#"(?:^|,)\s*shape\s*:\s*([\w-]+)"#, metadata) {
                        let shapes: [String: Shape] = [
                            "rect": .box, "rounded": .round, "stadium": .round, "diam": .diamond,
                            "decision": .diamond, "hex": .hexagon, "cyl": .cylinder,
                            "cylinder": .cylinder, "circle": .circle, "dbl-circ": .doubleCircle,
                            "subproc": .subroutine, "lean-r": .parallelogram, "trap-b": .trapezoid,
                        ]
                        guard let value = shapes[m[0]] else {
                            throw Failure(message: "Unsupported native shape: " + m[0])
                        }
                        shape = value
                    }
                    if let m = Self.match(#"(?:^|,)\s*label\s*:\s*"([^"]*)""#, metadata) {
                        label = Self.label(m[0])
                    }
                }
                if graph.groups[id] == nil {
                    try Self.add(id, label: label, shape: shape, group: stack.last, to: &graph)
                }
                if cursor < tokens.count, tokens[cursor] == ":::" {
                    cursor += 1
                    guard cursor < tokens.count else {
                        throw Failure(message: "Expected a class name.")
                    }
                    assignments[id, default: []] += tokens[cursor].split(separator: ",").map(
                        String.init)
                    cursor += 1
                }
                return id
            }
            var from = [try node(&graph)]
            while cursor < tokens.count, tokens[cursor] == "&" {
                cursor += 1
                from.append(try node(&graph))
            }
            while cursor < tokens.count {
                var edgeID: String?
                if cursor + 2 < tokens.count, tokens[cursor + 1] == "@" {
                    edgeID = tokens[cursor]
                    cursor += 2
                }
                var arrow = tokens[cursor]
                cursor += 1
                var label = ""
                if ["--", "-.", "=="].contains(arrow) {
                    var words: [String] = []
                    while cursor < tokens.count,
                        !["-->", "-.->", "==>", "->", "--->", "---->"].contains(tokens[cursor])
                    {
                        words.append(tokens[cursor])
                        cursor += 1
                    }
                    guard cursor < tokens.count else {
                        throw Failure(message: "An edge is missing its destination.")
                    }
                    arrow = tokens[cursor]
                    cursor += 1
                    label = Self.label(words.joined(separator: " "))
                }
                guard
                    [
                        "-->", "---", "----", "---->", "--->", "-.->", "==>", "===", "->", "<-->",
                        "<--", "<-.->", "<==>", "o--o", "x--x", "o-->", "x-->", "--o", "--x", "~~~",
                    ].contains(arrow)
                else { throw Failure(message: "Unsupported edge: " + arrow) }
                if cursor < tokens.count, tokens[cursor].hasPrefix("|") {
                    label = Self.label(String(tokens[cursor].dropFirst().dropLast()))
                    cursor += 1
                }
                var to = [try node(&graph)]
                while cursor < tokens.count, tokens[cursor] == "&" {
                    cursor += 1
                    to.append(try node(&graph))
                }
                for a in from {
                    for b in to {
                        let end: Tip =
                            arrow.hasSuffix("o")
                            ? .circle
                            : (arrow.hasSuffix("x")
                                ? .cross : (arrow.hasSuffix(">") ? .arrow : .none))
                        let start: Tip =
                            arrow.hasPrefix("o")
                            ? .circle
                            : (arrow.hasPrefix("x")
                                ? .cross : (arrow.hasPrefix("<") ? .arrow : .none))
                        var edge = Edge(
                            from: a, to: b, label: label, dashed: arrow.contains("."),
                            arrow: end != .none, tip: end, startTip: start,
                            weight: arrow.contains("=") ? 2.8 : 1.4, id: edgeID)
                        if arrow == "~~~" { edge.weight = 0 }
                        try Self.connect(edge, to: &graph)
                    }
                }
                from = to
            }
        }
        guard stack.isEmpty else { throw Failure(message: "A subgraph is missing end.") }
        for i in graph.nodes.indices {
            let names = assignments[graph.nodes[i].id] ?? []
            graph.nodes[i].classes = names
            if names.isEmpty, let style = graph.classStyles["default"] {
                graph.nodes[i].style = style
            }
            for name in names {
                guard let style = graph.classStyles[name] else {
                    throw Failure(message: "Undefined class: " + name)
                }
                graph.nodes[i].style = style
            }
        }
    }
    mutating func parseState(_ lines: [String], graph: inout Graph) throws {
        var stack: [String] = [], notes: [String] = [], regions: [String: String] = [:],
            regionCounts: [String: Int] = [:]
        var pendingNote: String?, noteLines: [String] = []
        func container() -> String? { stack.last.map { regions[$0] ?? $0 } }
        func scoped(_ id: String) -> String {
            id == "[*]" ? (container() ?? "root") + "::terminal" : id
        }
        for (index, line) in lines.enumerated() {
            if let target = pendingNote {
                if line == "end note" {
                    let id = "note-\(index)"
                    try Self.add(
                        id, label: noteLines.joined(separator: "\n"), group: container(), to: &graph
                    )
                    try Self.connect(
                        Edge(from: target, to: id, label: "", dashed: true, arrow: false),
                        to: &graph)
                    pendingNote = nil
                    noteLines = []
                } else {
                    noteLines.append(line)
                }
                continue
            }
            if let m = Self.match(#"^note\s+(?:left|right)\s+of\s+([\w.-]+)$"#, line) {
                pendingNote = m[0]
                continue
            }
            if let m = Self.match(#"^direction\s+(LR|RL|TB|TD|BT)$"#, line) {
                if let id = stack.last {
                    graph.groups[id]?.direction = m[0]
                } else {
                    graph.direction = m[0]
                }
                continue
            }
            if let m = Self.match(#"^state\s+(?:"([^"]+)"\s+as\s+)?([\w.-]+)\s*\{$"#, line) {
                let id = m[1],
                    title = m[0].isEmpty ? (graph.nodes.first { $0.id == id }?.label ?? id) : m[0]
                graph.nodes.removeAll { $0.id == id }
                graph.groups[id] = Group(title: title, parent: container())
                stack.append(id)
                continue
            }
            if line == "}" {
                guard !stack.isEmpty else {
                    throw Failure(message: "Unexpected state closing brace.")
                }
                stack.removeLast()
                continue
            }
            if line == "--" {
                guard let parent = stack.last else {
                    throw Failure(message: "Concurrent regions need a composite state.")
                }
                if regions[parent] == nil {
                    let first = parent + "::region0"
                    for i in graph.nodes.indices where graph.nodes[i].group == parent {
                        graph.nodes[i].group = first
                    }
                    for key in Array(graph.groups.keys) where graph.groups[key]?.parent == parent {
                        graph.groups[key]?.parent = first
                    }
                    graph.groups[first] = Group(title: "Region 1", parent: parent)
                    graph.groups[parent]?.direction = "LR"
                }
                let count = (regionCounts[parent] ?? 0) + 1
                regionCounts[parent] = count
                let next = parent + "::region\(count)"
                graph.groups[next] = Group(title: "Region \(count+1)", parent: parent)
                regions[parent] = next
                continue
            }
            if let m = Self.match(
                #"^state\s+([\w.-]+)\s+<<(choice|fork|join|history|history\*)>>$"#, line)
            {
                let shape: Shape =
                    m[1] == "choice"
                    ? .diamond : (["fork", "join"].contains(m[1]) ? .bar : .circle)
                try Self.add(
                    m[0], label: m[1].hasPrefix("history") ? (m[1] == "history" ? "H" : "H*") : "",
                    shape: shape, group: container(), to: &graph)
                continue
            }
            if let m = Self.match(#"^state\s+"(.+)"\s+as\s+([\w.-]+)$"#, line) {
                try Self.add(m[1], label: m[0], shape: .round, group: container(), to: &graph)
                continue
            }
            if let m = Self.match(#"^note\s+(left|right)\s+of\s+([\w.-]+)\s*:\s*(.+)$"#, line) {
                let id = "note-\(index)"
                try Self.add(id, label: m[2], group: container(), to: &graph)
                notes.append(id)
                try Self.connect(
                    Edge(from: m[1], to: id, label: "", dashed: true, arrow: false), to: &graph)
                continue
            }
            if let m = Self.match(
                #"^(\[\*\]|[\w.-]+)\s*-->\s*(\[\*\]|[\w.-]+)(?:\s*:\s*(.*))?$"#, line)
            {
                let a = m[0] == "[*]" ? scoped(m[0]) + "-start" : m[0],
                    b = m[1] == "[*]" ? scoped(m[1]) + "-end" : m[1]
                if graph.groups[a] == nil {
                    try Self.add(
                        a, label: m[0] == "[*]" ? "" : nil,
                        shape: m[0] == "[*]" ? .terminal : .round, group: container(), to: &graph)
                }
                if graph.groups[b] == nil {
                    try Self.add(
                        b, label: m[1] == "[*]" ? "" : nil, shape: m[1] == "[*]" ? .end : .round,
                        group: container(), to: &graph)
                }
                try Self.connect(Edge(from: a, to: b, label: Self.label(m[2])), to: &graph)
                continue
            }
            if let m = Self.match(#"^([\w.-]+)\s*:\s*(.+)$"#, line) {
                if graph.groups[m[0]] != nil {
                    graph.groups[m[0]]?.title = m[1]
                } else {
                    try Self.add(m[0], label: m[1], shape: .round, group: container(), to: &graph)
                }
                continue
            }
            if let m = Self.match(#"^state\s+([\w.-]+)$"#, line) {
                try Self.add(m[0], shape: .round, group: container(), to: &graph)
                continue
            }
            throw Failure(message: "Unsupported state statement: " + String(line.prefix(80)))
        }
        guard stack.isEmpty, pendingNote == nil else {
            throw Failure(message: "A composite state is missing its closing brace.")
        }
    }
    static func genericLabel(_ id: String) -> String {
        if let parts = match(#"^(.*)~([^~]+)~$"#, id) { return parts[0] + "<" + parts[1] + ">" }
        return id
    }
    mutating func parseClass(_ lines: [String], graph: inout Graph) throws {
        var open: String?, namespaces: [String] = []
        for line in lines {
            if let m = Self.match(#"^direction\s+(LR|RL|TB|TD|BT)$"#, line) {
                graph.direction = m[0]
                continue
            }
            if line == "}" {
                if open != nil {
                    open = nil
                } else if !namespaces.isEmpty {
                    namespaces.removeLast()
                } else {
                    throw Failure(message: "Unexpected closing brace.")
                }
                continue
            }
            if let id = open {
                try member(line, id: id, graph: &graph)
                continue
            }
            if let m = Self.match(#"^namespace\s+([\w.-]+)\s*\{$"#, line) {
                graph.groups[m[0]] = Group(title: m[0], parent: namespaces.last)
                namespaces.append(m[0])
                continue
            }
            if let m = Self.match(
                #"^class\s+([\w.-]+(?:~[^~]+~)?)(?:\["([^"]+)"\])?(\s*\{)?$"#, line)
            {
                try Self.add(
                    m[0], label: m[1].isEmpty ? Self.genericLabel(m[0]) : m[1],
                    group: namespaces.last, to: &graph)
                let i = graph.nodes.firstIndex { $0.id == m[0] }!
                graph.nodes[i].compartments = true
                if !m[2].isEmpty { open = m[0] }
                continue
            }
            if let m = Self.match(
                #"^<<(interface|abstract|service|enumeration)>>\s+([\w.-]+)$"#, line)
            {
                try Self.add(m[1], group: namespaces.last, to: &graph)
                let i = graph.nodes.firstIndex { $0.id == m[1] }!
                graph.nodes[i].label = "«" + m[0] + "»\n" + graph.nodes[i].label
                continue
            }
            if let m = Self.match(#"^([\w.-]+(?:~[^~]+~)?)\s*:\s*(.+)$"#, line) {
                try member(m[1], id: m[0], graph: &graph)
                continue
            }
            if let m = Self.match(
                #"^([\w.-]+(?:~[^~]+~)?)\s*(?:"([^"]+)"\s*)?(<\|--|--\|>|\.\.\|>|<\|\.\.|\*--|o--|-->|\.\.>|--|\.\.)\s*(?:"([^"]+)"\s*)?([\w.-]+(?:~[^~]+~)?)(?:\s*:\s*(.*))?$"#,
                line)
            {
                try Self.add(m[0], group: namespaces.last, to: &graph)
                try Self.add(m[4], group: namespaces.last, to: &graph)
                let start: Tip =
                    m[2].hasPrefix("<|")
                    ? .triangle
                    : (m[2] == "*--" ? .filledDiamond : (m[2] == "o--" ? .diamond : .none))
                let end: Tip =
                    m[2].hasSuffix("|>") ? .triangle : (m[2].hasSuffix(">") ? .arrow : .none)
                try Self.connect(
                    Edge(
                        from: m[0], to: m[4], label: m[5], dashed: m[2].contains(".."),
                        arrow: end != .none, tip: end, startTip: start, fromCardinality: m[1],
                        toCardinality: m[3]), to: &graph)
                continue
            }
            throw Failure(message: "Unsupported class statement: " + String(line.prefix(80)))
        }
        guard open == nil, namespaces.isEmpty else {
            throw Failure(message: "A class or namespace is missing its closing brace.")
        }
        for i in graph.nodes.indices { graph.nodes[i].compartments = true }
    }
}
