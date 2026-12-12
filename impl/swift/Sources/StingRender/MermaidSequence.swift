import Foundation
import OneShotUI

extension MermaidDiagram {
    enum NotePlacement: String {
        case over
        case left = "left of"
        case right = "right of"
    }
    enum SequenceEventKind: Equatable {
        case message, bidirectional, create, destroy, frame, branch, end, activate, deactivate
        case note(NotePlacement)
        var isMessage: Bool { self == .message || self == .bidirectional }
    }
    enum ActivationChange { case none, begin, end }
    struct SequenceEvent {
        var kind: SequenceEventKind, from = "", to = "", label = ""
        var dashed = false, tip = Tip.arrow, activation = ActivationChange.none, number: String?
        var depth = 0, frame: Int?, end: Int?, color: Ink?
    }
    mutating func sequence(_ lines: [String]) throws {
        var participants: [String] = [], names: [String: String] = [:], actors = Set<String>(),
            events: [SequenceEvent] = []
        var frames: [Int] = [], number: Int?, increment = 1,
            boxes: [(title: String, ids: [String], color: Ink)] = [], box: Int?
        func participant(_ id: String, _ name: String? = nil, actor: Bool = false) throws {
            if !participants.contains(id) {
                guard participants.count < 24 else {
                    throw Failure(message: "Sequence diagrams support up to 24 participants.")
                }
                participants.append(id)
                if let box { boxes[box].ids.append(id) }
            }
            names[id] = name ?? names[id] ?? id
            if actor { actors.insert(id) }
        }
        for line in lines {
            if let match = Self.match(#"^autonumber(?:\s+(\d+)(?:\s+(\d+))?)?$"#, line) {
                number = Int(match[0]) ?? 1
                increment = Int(match[1]) ?? 1
                guard increment > 0 else {
                    throw Failure(message: "Autonumber increment must be positive.")
                }
                continue
            }
            if line == "autonumber off" {
                number = nil
                continue
            }
            if let match = Self.match(#"^(participant|actor)\s+([\w.-]+)(?:\s+as\s+(.+))?$"#, line)
            {
                try participant(
                    match[1], match[2].isEmpty ? nil : Self.label(match[2]),
                    actor: match[0] == "actor")
                continue
            }
            if let match = Self.match(
                #"^create\s+(participant|actor)\s+([\w.-]+)(?:\s+as\s+(.+))?$"#, line)
            {
                try participant(
                    match[1], match[2].isEmpty ? nil : Self.label(match[2]),
                    actor: match[0] == "actor")
                events.append(.init(kind: .create, to: match[1], depth: frames.count))
                continue
            }
            if let match = Self.match(#"^destroy\s+([\w.-]+)$"#, line) {
                try participant(match[0])
                events.append(.init(kind: .destroy, to: match[0], depth: frames.count))
                continue
            }
            if let m = Self.match(
                #"^box(?:\s+(#[0-9a-fA-F]{3,6}|rgba?\([^)]+\)|[a-zA-Z]+))?(?:\s+(.+))?$"#, line)
            {
                guard box == nil else {
                    throw Failure(message: "Participant boxes cannot be nested.")
                }
                let c = Self.sequenceColor(m[0]) ?? .raised
                boxes.append((m[1].isEmpty ? m[0] : m[1], [], c))
                box = boxes.count - 1
                continue
            }
            if line == "end", frames.isEmpty, box != nil {
                box = nil
                continue
            }
            if let m = Self.match(
                #"^([\w.-]+?)\s*(<<-->>|<<->>|-->>|->>|-->|->|--x|-x|--\)|-\))\s*([+-]?)([\w.-]+)\s*:\s*(.*)$"#,
                line)
            {
                let sender = m[0], arrow = m[1], activationMarker = m[2], recipient = m[3]
                try participant(sender)
                try participant(recipient)
                let tip: Tip =
                    arrow.hasSuffix("x") ? .cross : (arrow.hasSuffix(">>") ? .arrow : .openArrow)
                let activation: ActivationChange
                switch activationMarker {
                case "+": activation = .begin
                case "-": activation = .end
                default: activation = .none
                }
                events.append(
                    .init(
                        kind: arrow.hasPrefix("<<") ? .bidirectional : .message,
                        from: sender, to: recipient, label: Self.label(m[4]),
                        dashed: arrow.contains("--"), tip: tip, activation: activation,
                        number: number.map(String.init), depth: frames.count))
                if let current = number {
                    guard current <= Int.max - increment else {
                        throw Failure(message: "Message numbers overflow.")
                    }
                    number = current + increment
                }
                continue
            }
            if let m = Self.match(
                #"^(?i:note)\s+(over|left of|right of)\s+([\w.-]+)(?:\s*,\s*([\w.-]+))?\s*:\s*(.*)$"#,
                line)
            {
                guard let placement = NotePlacement(rawValue: m[0]) else {
                    throw Failure(message: "Unsupported note placement.")
                }
                try participant(m[1])
                if !m[2].isEmpty { try participant(m[2]) }
                events.append(
                    .init(
                        kind: .note(placement), from: m[1], to: m[2].isEmpty ? m[1] : m[2],
                        label: Self.label(m[3]), depth: frames.count))
                continue
            }
            if let m = Self.match(#"^(loop|alt|opt|par|critical|break|rect)(?:\s+(.*))?$"#, line) {
                guard frames.count < 12 else {
                    throw Failure(message: "Sequence frame nesting exceeds 12.")
                }
                let id = events.count
                let label = m[0] == "rect" ? "" : m[0] + (m[1].isEmpty ? "" : " · " + m[1])
                let color = m[0] == "rect" ? Self.sequenceColor(m[1]) : nil
                events.append(
                    .init(kind: .frame, label: label, depth: frames.count, frame: id, color: color))
                frames.append(id)
                continue
            }
            if let match = Self.match(#"^(else|and|option)\s*(.*)$"#, line), let frame = frames.last
            {
                let label = match[0] + (match[1].isEmpty ? "" : " · " + match[1])
                events.append(
                    .init(kind: .branch, label: label, depth: frames.count - 1, frame: frame))
                continue
            }
            if line == "end", let frame = frames.popLast() {
                events[frame].end = events.count
                events.append(.init(kind: .end, depth: frames.count, frame: frame))
                continue
            }
            if let match = Self.match(#"^(activate|deactivate)\s+([\w.-]+)$"#, line) {
                try participant(match[1])
                events.append(
                    .init(
                        kind: match[0] == "activate" ? .activate : .deactivate,
                        from: match[1], to: match[1], depth: frames.count))
                continue
            }
            throw Failure(message: "Unsupported sequence statement: " + String(line.prefix(100)))
        }
        guard frames.isEmpty, box == nil, !participants.isEmpty, events.count <= 200 else {
            throw Failure(
                message:
                    "Close sequence frames and participant boxes; limit diagrams to 200 events.")
        }
        nodeCount = participants.count
        firstNodeID = participants.first
        edgeCount = events.filter { $0.kind.isMessage }.count
        labels = participants.map { names[$0] ?? $0 } + events.map(\.label).filter { !$0.isEmpty }
        let margin = 200.0 + Double(events.map(\.depth).max() ?? 0) * 14, spacing = 240.0,
            headerHeight = 86.0
        width = max(440, Double(participants.count - 1) * spacing + margin * 2)
        let centers = Dictionary(
            uniqueKeysWithValues: participants.enumerated().map {
                ($0.element, margin + Double($0.offset) * spacing)
            })
        var rows: [(top: Double, height: Double)] = [], y = headerHeight + 56
        for event in events {
            let a = centers[event.from] ?? margin, b = centers[event.to] ?? margin
            let labelWidth: Double
            if case .note(let placement) = event.kind {
                labelWidth = placement == .over ? max(152, abs(b - a) + 140) : 152
            } else if [SequenceEventKind.frame, .branch].contains(event.kind) {
                labelWidth = max(80, min(240, margin - 48 - Double(event.depth) * 14))
            } else {
                labelWidth = a == b ? 166 : max(140, abs(b - a) - 24)
            }
            let text = (event.number.map { $0 + ". " } ?? "") + event.label
            let lineCount = max(
                1,
                text.components(separatedBy: "\n").flatMap {
                    TextTypography.chunks($0, width: labelWidth, size: 13, mono: false)
                }.count)
            let h: Double
            switch event.kind {
            case .activate, .deactivate, .end, .destroy: h = 24
            case .create: h = headerHeight + 12
            case .message, .bidirectional, .note, .frame, .branch:
                h =
                    max(56, Double(lineCount) * 20 + 32)
                    + (a == b && event.kind == .message ? 24 : 0)
            }
            rows.append((y, h))
            y += h
        }
        height = y + headerHeight + 42
        // Frame backgrounds precede lifelines, activations, and all message labels.
        for (i, event) in events.enumerated() where event.kind == .frame {
            guard let end = event.end else { continue }
            let left = 18 + Double(event.depth) * 14,
                r = Rect(
                    left, rows[i].top, width - left * 2,
                    rows[end].top + rows[end].height - rows[i].top)
            let style = NodeStyle(
                fill: event.color?.opacity(0.12) ?? .panel.opacity(0.18), stroke: .line,
                text: .text, lineWidth: 1)
            elements.append(.styledBox(r, 4, style))
            geometry.groups["frame-\(i)"] = r
        }
        for item in boxes where !item.ids.isEmpty {
            let xs = item.ids.compactMap { centers[$0] }, left = (xs.min() ?? margin) - 90,
                right = (xs.max() ?? margin) + 90
            let r = Rect(left, 18, right - left, height - 36)
            elements.append(
                .styledBox(
                    r, 8,
                    NodeStyle(
                        fill: item.color.opacity(0.08), stroke: item.color.opacity(0.5),
                        text: .text, lineWidth: 1)))
            text(item.title, in: Rect(left + 10, 24, right - left - 20, 22), size: 12)
        }
        var creates: [String: Double] = [:], destroys: [String: Double] = [:]
        for (i, event) in events.enumerated() {
            if event.kind == .create { creates[event.to] = rows[i].top }
            if event.kind == .destroy {
                guard
                    let message = (i + 1..<events.count).first(where: {
                        events[$0].kind.isMessage
                            && (events[$0].to == event.to || events[$0].from == event.to)
                    })
                else {
                    throw Failure(
                        message: "Destroy must be followed by a message involving " + event.to)
                }
                destroys[event.to] = rows[message].top + rows[message].height - 10
            }
        }
        for id in participants {
            let x = centers[id]!, top = creates[id] ?? 48,
                bottom = destroys[id] ?? height - headerHeight - 24
            line((x, top + headerHeight), (x, bottom), dashed: true)
            geometry.lifelines[id] = Rect(
                x, top + headerHeight, 0, max(0, bottom - top - headerHeight))
            let r = Rect(x - 82, top, 164, headerHeight - 8)
            geometry.nodes[id] = r
            for header in [r]
                + (destroys[id] == nil && creates[id] == nil
                    ? [Rect(x - 82, height - headerHeight - 14, 164, headerHeight - 8)] : [])
            {
                if actors.contains(id) {
                    let cy = header.y + 12
                    elements.append(.ellipse(Rect(x - 7, cy - 7, 14, 14), .text))
                    line((x, cy + 7), (x, cy + 30))
                    line((x - 16, cy + 17), (x + 16, cy + 17))
                    line((x, cy + 30), (x - 13, cy + 43))
                    line((x, cy + 30), (x + 13, cy + 43))
                    text(
                        names[id] ?? id, in: Rect(header.x, header.y + 55, header.width, 24),
                        size: 13)
                } else {
                    elements.append(.box(header, 7))
                    text(
                        names[id] ?? id,
                        in: Rect(
                            header.x + 10, header.y + 8, header.width - 20, header.height - 16),
                        size: 14)
                }
            }
        }
        var active: [String: [Double]] = [:]
        func closeActivation(_ id: String, at y: Double) throws -> Rect {
            guard var stack = active[id], let start = stack.popLast() else {
                throw Failure(message: "Cannot deactivate inactive participant " + id)
            }
            active[id] = stack
            return Rect(centers[id]! - 6 + Double(stack.count) * 6, start, 12, max(8, y - start))
        }
        for (i, event) in events.enumerated() {
            let baseline = rows[i].top + rows[i].height - 10
            if event.kind == .activate { active[event.to, default: []].append(rows[i].top) }
            if event.kind == .deactivate {
                geometry.activations.append(try closeActivation(event.to, at: rows[i].top))
            }
            if event.activation == .begin { active[event.to, default: []].append(baseline) }
            if event.activation == .end {
                geometry.activations.append(try closeActivation(event.from, at: baseline))
            }
        }
        for (id, stack) in active {
            for (level, start) in stack.enumerated() {
                geometry.activations.append(
                    Rect(centers[id]! - 6 + Double(level) * 6, start, 12, max(8, y - start)))
            }
        }
        for r in geometry.activations {
            elements.append(
                .styledBox(
                    r, 1, NodeStyle(fill: .selected, stroke: .accent, text: .text, lineWidth: 1)))
        }
        for (i, event) in events.enumerated() {
            let top = rows[i].top, h = rows[i].height, a = centers[event.from] ?? margin,
                b = centers[event.to] ?? margin
            switch event.kind {
            case .message, .bidirectional:
                let label = (event.number.map { $0 + ". " } ?? "") + event.label,
                    baseline = top + h - 10
                var points: [Point]
                if a == b {
                    points = [
                        Point(a, baseline - 22), Point(a + 100, baseline - 22),
                        Point(a + 100, baseline), Point(a, baseline),
                    ]
                    text(label, in: Rect(a + 12, top, 166, h - 34), size: 13)
                } else {
                    points = [Point(a, baseline), Point(b, baseline)]
                    text(label, in: Rect(min(a, b) + 12, top, abs(a - b) - 24, h - 20), size: 13)
                }
                geometry.routes.append(Route(from: event.from, to: event.to, points: points))
                for j in 1..<points.count {
                    arrow(
                        (points[j - 1].x, points[j - 1].y), (points[j].x, points[j].y),
                        dashed: event.dashed, head: j == points.count - 1, tip: event.tip)
                }
                if event.kind == .bidirectional, points.count >= 2 {
                    arrow(
                        (points[1].x, points[1].y), (points[0].x, points[0].y), tip: event.tip,
                        drawShaft: false)
                }
            case .note(let placement):
                let w = placement == .over ? max(172, abs(b - a) + 164) : 172
                let left: Double
                switch placement {
                case .left: left = a - w - 14
                case .right: left = a + 14
                case .over: left = min(a, b) - 82
                }
                let r = Rect(left, top + 4, w, h - 8)
                geometry.labels.append(r)
                elements.append(
                    .styledBox(
                        r, 3,
                        NodeStyle(
                            fill: .selected, stroke: .accent.opacity(0.65), text: .text,
                            lineWidth: 1)))
                text(
                    event.label, in: Rect(r.x + 10, r.y + 8, r.width - 20, r.height - 16), size: 13)
            case .frame, .branch:
                let left = 28 + Double(event.depth) * 14
                if event.kind == .branch {
                    line((left - 10, top), (width - left + 10, top), dashed: true)
                }
                let labelWidth = min(
                    max(80, margin - left - 20),
                    max(60, Self.measuredWidth(event.label, size: 13) + 20))
                let labelRect = Rect(left, top + 6, labelWidth, h - 14)
                elements.append(
                    .styledBox(
                        labelRect, 3,
                        NodeStyle(fill: .raised, stroke: .line, text: .accent, lineWidth: 0.8)))
                text(
                    event.label,
                    in: Rect(
                        labelRect.x + 8, labelRect.y + 4, labelRect.width - 16, labelRect.height - 8
                    ), size: 13, ink: .accent)
            case .destroy:
                let end = destroys[event.to] ?? top + 12
                line((b - 10, end - 10), (b + 10, end + 10))
                line((b - 10, end + 10), (b + 10, end - 10))
            case .create, .end, .activate, .deactivate: break
            }
        }
        normalizeGeometry()
    }
    static func sequenceColor(_ source: String) -> Ink? {
        if let color = color(source) { return color }
        if let m = match(#"^rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?\)$"#, source),
            let r = Double(m[0]), let g = Double(m[1]), let b = Double(m[2]), r <= 255, g <= 255,
            b <= 255
        {
            return Ink(r / 255, g / 255, b / 255, Double(m[3]) ?? 1)
        }
        return nil
    }
}
