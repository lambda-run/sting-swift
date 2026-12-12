import OneShotUI
import Foundation
import StingProtocol

public struct TubePoint: Sendable, Equatable {
    public var x, y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}
public struct TubeSlot: Sendable, Equatable { public var column, row: Int }

public struct TubeMapState: Sendable {
    public var workspaceID = ""
    public var positions: [String: TubeSlot] = [:]
    public var offsetX = 0.0, offsetY = 0.0, zoom = 1.0
    public var selectedStation: String?
    public var selectedMessage: String?
    public var arrivals: [String: Double] = [:]
    public var teamFlow = false
    public var automaticallyFits = true
    public init() {}
    public mutating func reconcile(_ graph: AgentTubeGraph, now: Double) {
        let changed = workspaceID != graph.scopeID
        if changed {
            self = TubeMapState()
            workspaceID = graph.scopeID
        }
        teamFlow = graph.taskID != nil
        let ids = Set(graph.stations.map(\.id))
        positions = positions.filter { ids.contains($0.key) }
        for station in graph.stations where positions[station.id] == nil {
            if let role = station.role {
                switch role {
                case .coordinator: positions[station.id] = TubeSlot(column: 1, row: 1)
                case .builder: positions[station.id] = TubeSlot(column: 1, row: 2)
                case .reviewer: positions[station.id] = TubeSlot(column: 3, row: 1)
                }
                continue
            }
            if teamFlow {
                if station.endpoint.kind == .person {
                    positions[station.id] = TubeSlot(column: 0, row: 1)
                    continue
                }
                if station.endpoint.kind == .tool {
                    let owner = graph.messages.first {
                        $0.communication.destination.id == station.id
                            && $0.communication.kind == .toolCall
                    }?.communication.source.id
                    let role = owner.flatMap { graph.station($0)?.role }
                    let column = role == .builder ? 2 : (role == .reviewer ? 4 : 0)
                    var row = role == .builder ? 2 : 0
                    while positions.values.contains(where: { $0.column == column && $0.row == row })
                    { row += 1 }
                    positions[station.id] = TubeSlot(column: column, row: row)
                    continue
                }
            }
            // Separate kinds into lanes so a route never appears to pass through
            // an unrelated agent merely because it occupies an intermediate column.
            let columns =
                station.endpoint.kind == .person
                ? [0] : (station.endpoint.kind == .tool ? [3] : [1, 2])
            let column =
                columns.min { a, b in
                    positions.values.filter { $0.column == a }.count
                        < positions.values.filter { $0.column == b }.count
                } ?? 1
            let occupied = Set(positions.values.filter { $0.column == column }.map(\.row))
            var row = 0
            while occupied.contains(row) { row += 1 }
            positions[station.id] = TubeSlot(column: column, row: row)
        }
        let messageIDs = Set(graph.messages.map(\.id))
        let previous = Set(arrivals.keys)
        arrivals = arrivals.filter { messageIDs.contains($0.key) }
        for message in graph.messages where arrivals[message.id] == nil {
            // Initial history is static. Only active or newly observed events move.
            arrivals[message.id] = (changed && !message.active) ? now - 10 : now
        }
        if previous.isEmpty, !changed {
            for message in graph.messages where !message.active { arrivals[message.id] = now - 10 }
        }
    }
    public var worldSize: TubePoint {
        TubePoint(
            Double((positions.values.map(\.column).max() ?? 2) + 1) * 215 + 60,
            Double((positions.values.map(\.row).max() ?? 0) + 1) * 120 + 65)
    }
    public mutating func clamp(in rect: Rect) {
        let world = worldSize
        offsetX = min(max(0, offsetX), max(0, world.x * zoom - rect.width))
        offsetY = min(max(0, offsetY), max(0, world.y * zoom - rect.height))
    }
    public mutating func fit(in rect: Rect) {
        guard rect.width > 0, rect.height > 0 else { return }
        automaticallyFits = true
        zoom = min(1.35, max(0.35, min(rect.width / worldSize.x, rect.height / worldSize.y)))
        offsetX = 0
        offsetY = 0
        clamp(in: rect)
    }
    public func animates(_ graph: AgentTubeGraph, now: Double) -> Bool {
        graph.hasRunningActivity || arrivals.values.contains { now - $0 < 1.4 }
    }
}

public struct TubeRoute: Sendable {
    public let id: String
    public let source, destination: String
    public let category: Int
    public let messages: [TubeMessage]
    public let points: [TubePoint]
    public func point(at fraction: Double) -> TubePoint {
        let lengths = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        var distance = lengths.reduce(0, +) * min(1, max(0, fraction))
        for (i, length) in lengths.enumerated() {
            if distance <= length || i == lengths.count - 1 {
                let t = length > 0 ? min(1, distance / length) : 0
                return TubePoint(
                    points[i].x + (points[i + 1].x - points[i].x) * t,
                    points[i].y + (points[i + 1].y - points[i].y) * t)
            }
            distance -= length
        }
        return points.first ?? TubePoint(0, 0)
    }
}

public enum AgentTubeLayout {
    public static func viewport(in rect: Rect) -> Rect {
        Rect(rect.x + 12, rect.y + 43, max(0, rect.width - 24), max(0, rect.height - 74))
    }
    public static func ink(_ category: Int) -> Ink {
        category == 0
            ? Ink(0.48, 0.43, 0.86) : (category == 1 ? Ink(0.9, 0.36, 0.18) : Ink(0.08, 0.62, 0.48))
    }
    public static func stationPoint(_ id: String, state: TubeMapState, in viewport: Rect)
        -> TubePoint
    {
        let slot = state.positions[id] ?? TubeSlot(column: 1, row: 0)
        let centeredX = max(0, (viewport.width - state.worldSize.x * state.zoom) / 2)
        let centeredY = max(0, (viewport.height - state.worldSize.y * state.zoom) / 2)
        return TubePoint(
            viewport.x + centeredX + (55 + Double(slot.column) * 215) * state.zoom - state.offsetX,
            viewport.y + centeredY + 46 + Double(slot.row) * 120 * state.zoom - state.offsetY)
    }
    public static func routes(_ graph: AgentTubeGraph, state: TubeMapState, in viewport: Rect)
        -> [TubeRoute]
    {
        func point(_ id: String) -> TubePoint { stationPoint(id, state: state, in: viewport) }
        let groups = Dictionary(grouping: graph.messages.filter { !$0.auxiliary }, by: \.routeID)
        return groups.keys.sorted().compactMap { id in
            guard let messages = groups[id], let first = messages.first else { return nil }
            let
                ends = [first.communication.source.id, first.communication.destination.id].sorted {
                    let a = point($0), b = point($1)
                    return a.x == b.x ? a.y < b.y : a.x < b.x
                }, a = point(ends[0]), b = point(ends[1])
            let dx = b.x - a.x, dy = b.y - a.y, signX = dx < 0 ? -1.0 : 1.0,
                signY = dy < 0 ? -1.0 : 1.0
            let points: [TubePoint]
            if abs(dx) < 1 {
                points = [a, b]
            } else if abs(dy) < 1 {
                let blocked = graph.stations.contains { station in
                    guard station.id != ends[0], station.id != ends[1] else { return false }
                    let p = point(station.id)
                    return abs(p.y - a.y) < 1 && p.x > min(a.x, b.x) && p.x < max(a.x, b.x)
                }
                if blocked {
                    let bend = 34 * state.zoom
                    points = [
                        a, TubePoint(a.x + signX * 18 * state.zoom, a.y),
                        TubePoint(a.x + signX * (18 * state.zoom + bend), a.y + bend),
                        TubePoint(b.x - signX * (18 * state.zoom + bend), b.y + bend),
                        TubePoint(b.x - signX * 18 * state.zoom, b.y), b,
                    ]
                } else {
                    points = [a, b]
                }
            } else {
                let diagonal = min(abs(dx), abs(dy))
                let elbow = TubePoint(a.x + signX * diagonal, a.y + signY * diagonal)
                let candidate = [a, elbow, b]
                let obstructed = graph.stations.contains { station in
                    guard !ends.contains(station.id) else { return false }
                    let p = point(station.id)
                    return zip(candidate, candidate.dropFirst()).contains { u, v in
                        let vx = v.x - u.x, vy = v.y - u.y, length = vx * vx + vy * vy
                        let t =
                            length > 0
                            ? max(0, min(1, ((p.x - u.x) * vx + (p.y - u.y) * vy) / length)) : 0
                        return hypot(p.x - u.x - t * vx, p.y - u.y - t * vy) < 18
                    }
                }
                if !obstructed {
                    return TubeRoute(
                        id: id, source: ends[0], destination: ends[1], category: first.category,
                        messages: messages, points: candidate)
                }
                // Turn in the gap before the next station lane. Diagonals across
                // the canvas would pass through another agent's label.
                let rail = max(a.x, b.x) - 22 * state.zoom
                let corner = min(10 * state.zoom, min(abs(dx) / 4, abs(dy) / 2))
                func blocked(_ y: Double, _ x1: Double, _ x2: Double) -> Bool {
                    graph.stations.contains { station in
                        guard station.id != ends[0], station.id != ends[1] else { return false }
                        let p = point(station.id)
                        return abs(p.y - y) < 1 && p.x > min(x1, x2) && p.x < max(x1, x2)
                    }
                }
                let startY = a.y + (blocked(a.y, a.x, rail) ? 34 * state.zoom : 0)
                let endY = b.y + (blocked(b.y, rail, b.x) ? 34 * state.zoom : 0)
                var route = [a]
                if startY != a.y {
                    route += [
                        TubePoint(a.x + signX * 18 * state.zoom, a.y),
                        TubePoint(a.x + signX * 52 * state.zoom, startY),
                    ]
                }
                if abs(endY - startY) > 1 {
                    let direction = endY < startY ? -1.0 : 1.0
                    route += [
                        TubePoint(rail - signX * corner, startY),
                        TubePoint(rail, startY + direction * corner),
                        TubePoint(rail, endY - direction * corner),
                        TubePoint(rail + signX * corner, endY),
                    ]
                }
                if endY != b.y {
                    route += [
                        TubePoint(b.x - signX * 52 * state.zoom, endY),
                        TubePoint(b.x - signX * 18 * state.zoom, b.y),
                    ]
                }
                route.append(b)
                points = route
            }
            return TubeRoute(
                id: id, source: ends[0], destination: ends[1], category: first.category,
                messages: messages, points: points)
        }
    }

    public static func draw(
        _ graph: AgentTubeGraph, state: TubeMapState, now: Double, reduceMotion: Bool,
        in rect: Rect, into list: inout DisplayList
    ) {
        guard rect.height >= 86, rect.width >= 80 else { return }
        let viewport = viewport(in: rect)
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        let legend: [(String, Int)] =
            graph.taskID == nil
            ? [("Messages", 0), ("Tools", 1), ("Handoffs", 2)]
            : [("Coordination", 0), ("Work", 1), ("Review", 2)]
        for (i, item) in legend.enumerated() {
            let x = rect.x + 16 + Double(i) * 102
            list.commands.append(.line(x, rect.y + 18, x + 16, rect.y + 18, 3, ink(item.1)))
            list.text(item.0, x + 22, rect.y + 10, 76, size: 10, ink: .muted)
        }
        let controls: [(String, HitAction)] = [
            ("−", .tubeZoomOut), ("+", .tubeZoomIn), ("Fit", .tubeFit),
        ]
        for (i, item) in controls.enumerated() {
            let target = Rect(rect.x + rect.width - 124 + Double(i) * 38, rect.y + 4, 34, 28)
            if target.x < rect.x + 320 { continue }
            list.commands.append(.rounded(target, 6, .raised))
            list.commands.append(.centerText(target, item.0, 12, .text, false))
            list.hits.append(
                HitRegion(
                    target, item.1,
                    accessibility: .init(label: item.1 == .tubeFit
                        ? "Fit Tube map"
                        : (item.1 == .tubeZoomIn ? "Zoom in Tube map" : "Zoom out Tube map"))))
        }
        if graph.stations.isEmpty {
            list.text(
                "No agent activity in this workspace yet", viewport.x + 16, viewport.y + 24,
                max(0, viewport.width - 32), size: 14)
            list.text(
                "Model conversations and agent handoffs appear here as they happen.",
                viewport.x + 16, viewport.y + 53, max(0, viewport.width - 32), size: 11, ink: .muted
            )
            let target = Rect(
                viewport.x + 16, viewport.y + 85, min(170, max(0, viewport.width - 32)), 32)
            list.commands.append(.rounded(target, 7, .selected))
            list.commands.append(.centerText(target, "Create an agent…", 12, .accent, false))
            list.hits.append(
                HitRegion(target, .tubeNewAgent, accessibility: .init(label: "Create an agent")))
        }
        list.commands.append(.clip(viewport))
        var stationHits: [HitRegion] = []
        let routes = routes(graph, state: state, in: viewport)
        for route in routes {
            let color = ink(route.category)
            for (a, b) in zip(route.points, route.points.dropFirst()) {
                list.commands.append(.line(a.x, a.y, b.x, b.y, 8, color))
                let steps = max(1, min(128, Int(hypot(b.x - a.x, b.y - a.y) / 12)))
                for step in 0...steps {
                    let t = Double(step) / Double(steps)
                    let target = Rect(a.x + (b.x - a.x) * t - 8, a.y + (b.y - a.y) * t - 8, 16, 16)
                        .clipped(to: viewport)
                    if target.width > 0, target.height > 0 {
                        list.hits.append(
                            HitRegion(
                                target, .tubeRoute, route.id,
                                accessibility: .init(label:
                                    "Inspect \(route.messages.count) recorded messages on this route")
                            ))
                    }
                }
            }
            for point in route.points.dropFirst().dropLast() {
                list.commands.append(.ellipse(Rect(point.x - 4, point.y - 4, 8, 8), color))
            }
            let middle = route.point(at: 0.5),
                target = Rect(middle.x - 12, middle.y - 12, 24, 24).clipped(to: viewport)
            if target.width > 0, target.height > 0 {
                list.hits.append(
                    HitRegion(
                        target, .tubeRoute, route.id,
                        accessibility: .init(label:
                            "Inspect \(route.messages.count) recorded messages on this route")))
                if route.messages.count > 3 {
                    list.text(
                        String(route.messages.count), middle.x + 10, middle.y - 20, 50, size: 10,
                        ink: .muted)
                }
            }
        }
        for station in graph.stations {
            guard state.positions[station.id] != nil else { continue }
            let location = stationPoint(station.id, state: state, in: viewport), x = location.x,
                y = location.y
            let width = min(180, max(110, 210 * state.zoom - 20))
            let target = Rect(x - 16, y - 16, 32, 32).clipped(to: viewport)
            // A branch rising to the right needs its label below the stop;
            // otherwise the label backing erases the diagonal track.
            let below =
                station.endpoint.kind == .tool
                || routes.contains { route in
                    let neighbor: TubePoint?
                    if route.source == station.id {
                        neighbor = route.points.dropFirst().first
                    } else if route.destination == station.id {
                        neighbor = route.points.dropLast().last
                    } else {
                        neighbor = nil
                    }
                    return neighbor.map { $0.x > x + 1 && $0.y < y - 1 } ?? false
                }
            let labelTop = below ? y + 14 : y - 44
            let label = Rect(x + 12, labelTop, width, 40).clipped(to: viewport)
            guard (target.width > 0 && target.height > 0) || (label.width > 0 && label.height > 0)
            else { continue }
            // Quiet label backing prevents cross-links from crossing the text.
            list.fill(label, .panel)
            if station.endpoint.kind == .tool {
                let connected = routes.filter {
                    $0.source == station.id || $0.destination == station.id
                }
                if connected.count > 1 {
                    list.commands.append(.ellipse(Rect(x - 10, y - 10, 20, 20), .text))
                    list.commands.append(.ellipse(Rect(x - 6, y - 6, 12, 12), .panel))
                } else {
                    list.commands.append(
                        .line(x, y - 8, x, y + 8, 4, ink(connected.first?.category ?? 1)))
                }
            } else if station.endpoint.kind == .person {
                list.commands.append(.ellipse(Rect(x - 6, y - 6, 12, 12), .panel))
                list.commands.append(.roundedStroke(Rect(x - 7, y - 7, 14, 14), 7, 2, .text))
            } else {
                let hub = station.role == .coordinator
                let radius = hub ? 15.0 : 7.0
                list.commands.append(
                    .ellipse(Rect(x - radius, y - radius, radius * 2, radius * 2), .text))
                list.commands.append(
                    .ellipse(
                        Rect(x - radius + 2.5, y - radius + 2.5, radius * 2 - 5, radius * 2 - 5),
                        .panel))
            }
            if station.id == state.selectedStation {
                list.commands.append(.roundedStroke(Rect(x - 16, y - 16, 32, 32), 10, 1.5, .accent))
            }
            list.text(station.endpoint.name, x + 16, labelTop + 2, width - 4, size: 13)
            let role =
                station.endpoint.kind == .agent
                ? "Agent" : (station.endpoint.kind == .tool ? "Tool" : "Human")
            let detail =
                station.endpoint.kind == .person
                ? role
                : (station.role == nil ? role + " · " + station.statusTitle : station.statusTitle)
            list.text(
                detail, x + 16, labelTop + 22, width - 4, size: 10,
                ink: station.status == .failed ? .syntaxString : .muted)
            for hitRect in [target, label] where hitRect.width > 0 && hitRect.height > 0 {
                stationHits.append(
                    HitRegion(
                        hitRect, .tubeStation, station.id,
                        accessibility: .init(label:
                            "\(station.endpoint.name), \(role), \(station.statusTitle). Inspect actual activity")
                    ))
            }
        }
        for route in routes {
            var visible = Array(route.messages.suffix(3))
            if let selected = state.selectedMessage,
                let message = route.messages.first(where: { $0.id == selected }),
                !visible.contains(where: { $0.id == selected })
            {
                visible.insert(message, at: 0)
            }
            for (i, message) in visible.enumerated() {
                let fraction = 0.28 + Double(i) * 0.16,
                    forward = message.communication.source.id == route.source
                let elapsed = now - (state.arrivals[message.id] ?? now - 10)
                let transit = reduceMotion ? 1 : min(1, max(0, elapsed / 1.2))
                let progress = forward ? fraction * transit : 1 - fraction * transit
                let point = route.point(at: progress)
                let radius = message.active && !reduceMotion ? 5.5 + sin(now * 4) * 0.8 : 5.5
                let target = Rect(point.x - 11, point.y - 11, 22, 22).clipped(to: viewport)
                guard target.width > 0, target.height > 0 else { continue }
                let color: Ink
                switch message.status {
                case .failed: color = .danger
                case .cancelled: color = .muted
                default: color = ink(message.category)
                }
                let token = Rect(point.x - radius, point.y - radius, radius * 2, radius * 2)
                list.commands.append(.ellipse(token, color))
                list.commands.append(.arc(token, 0, 2 * .pi, 2.5, .panel))
                if message.waitingForApproval {
                    let ring = radius + 3, circumference = 2 * .pi * ring
                    for start in stride(from: 0.0, to: circumference, by: 5.5) {
                        list.commands.append(.arc(token.inset(-3), start / ring,
                            min(start + 3, circumference) / ring, 1.5, .muted))
                    }
                }
                if message.id == state.selectedMessage {
                    list.commands.append(
                        .roundedStroke(Rect(point.x - 10, point.y - 10, 20, 20), 7, 1.5, .text))
                }
                list.hits.append(
                    HitRegion(
                        target, .tubeMessage, message.id,
                        accessibility: .init(label:
                            "\(message.communication.kind.title), \(message.communication.source.name) to \(message.communication.destination.name), \(message.statusTitle): \(message.preview)")
                    ))
            }
        }
        list.hits.append(contentsOf: stationHits)
        list.commands.append(.unclip)
        list.text(
            "\(graph.messages.count) of \(graph.totalCount) recorded events · scroll to pan · shift-scroll sideways · \(Int(state.zoom*100))%",
            rect.x + 16, rect.y + rect.height - 23, max(0, rect.width - 32), size: 10, ink: .muted)
    }
}
