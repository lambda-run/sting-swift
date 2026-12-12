import Foundation

/// Positions and links for a sibling group, in units of that group's spacing.
/// Brushes of related nodes use the same solver at each zoom level.
struct UILibraryNetworkForceLayer: Sendable {
    typealias Point = SIMD2<Double>

    struct Spring: Sendable {
        let from, to: Int
        let length: Double
    }

    private(set) var home: [Point] = []
    private(set) var positions: [Point] = []
    private var velocities: [Point] = []
    private(set) var springs: [Spring] = []
    private(set) var degrees: [Int] = []
    private let seed: UInt64

    init(count: Int, seed: UInt64) {
        self.seed = seed
        resize(to: count)
    }

    mutating func resize(to count: Int) {
        let previous = positions.count
        if count < previous {
            home.removeLast(previous - count)
            positions.removeLast(previous - count)
            velocities.removeLast(previous - count)
            for spring in springs where spring.from >= count && spring.to < count { degrees[spring.to] -= 1 }
            springs.removeAll { $0.from >= count }
            degrees.removeLast(previous - count)
        } else {
            for index in previous..<count {
                let anchor = Self.anchor(index, seed: seed)
                home.append(anchor)
                positions.append(anchor)
                velocities.append(.zero)
                degrees.append(0)
                guard index > 0 else { continue }
                let neighbors = nearestPredecessors(to: index)
                connect(index, to: neighbors.first)
                if index.isMultiple(of: 5) { connect(index, to: neighbors.second) }
            }
        }
    }

    mutating func move(_ index: Int, to position: Point) {
        guard positions.indices.contains(index) else { return }
        positions[index] = position
        velocities[index] = .zero
    }

    mutating func step(pinned: Int? = nil, bridge: (index: Int, offset: Point)? = nil) {
        guard positions.count > 1 else { return }
        var forces = Array(repeating: Point.zero, count: positions.count)
        for spring in springs {
            var delta = positions[spring.to] - positions[spring.from]
            if let bridge {
                if spring.to == bridge.index { delta += bridge.offset }
                if spring.from == bridge.index { delta -= bridge.offset }
            }
            let length = max(0.001, Self.length(delta))
            let pull = delta * (max(-2, min(2, length - spring.length)) * 0.15 / length)
            forces[spring.from] += pull
            forces[spring.to] -= pull
        }
        if positions.count <= 32 {
            for i in positions.indices {
                for j in 0..<i { repel(i, from: j, into: &forces) }
            }
        } else {
            // A spatial hash bounds aggregate repulsion to nearby communities.
            var cells: [Cell: [Int]] = [:]
            for (i, point) in positions.enumerated() {
                let cell = Cell(point)
                for y in (cell.y - 1)...(cell.y + 1) {
                    for x in (cell.x - 1)...(cell.x + 1) {
                        guard let neighbors = cells[Cell(x: x, y: y)] else { continue }
                        for j in neighbors { repel(i, from: j, into: &forces) }
                    }
                }
                cells[cell, default: []].append(i)
            }
        }
        for i in positions.indices where i != pinned {
            let anchor = home[i]
            let displacement = positions[i] - anchor
            let acceleration = forces[i] - displacement * 0.025
            velocities[i] = velocities[i] * 0.82 + acceleration * 0.22
            let speed = Self.length(velocities[i])
            if speed > 0.28 { velocities[i] *= 0.28 / speed }
            let offset = displacement + velocities[i]
            let distance = Self.length(offset)
            // Let a node released outside its usual range ease back over multiple ticks.
            let limit = max(2.8, Self.length(displacement))
            positions[i] = distance > limit ? anchor + offset * (limit / distance) : anchor + offset
        }
    }

    static func anchor(_ index: Int, seed: UInt64) -> Point {
        guard index > 0 else { return .zero }
        let hash = mix(UInt64(index) &+ seed)
        let phase = Double(mix(seed) & 0xfff) * (2 * .pi / 4096)
        let jitter = Double(hash & 0xff) / 255 - 0.5
        let angle = Double(index) * 2.399963229728653 + phase
        let radius = max(0.5, sqrt(Double(index)) + jitter * 0.88)
        return Point(cos(angle), sin(angle)) * radius
            + Point(jitter, Double((hash >> 8) & 0xff) / 255 - 0.5) * 0.48
    }

    static func mix(_ seed: UInt64) -> UInt64 {
        var hash = seed &+ 0x9e3779b97f4a7c15
        hash = (hash ^ (hash >> 30)) &* 0xbf58476d1ce4e5b9
        hash = (hash ^ (hash >> 27)) &* 0x94d049bb133111eb
        return hash ^ (hash >> 31)
    }

    static func lengthSquared(_ point: Point) -> Double { point.x * point.x + point.y * point.y }
    static func length(_ point: Point) -> Double { sqrt(lengthSquared(point)) }

    private mutating func connect(_ index: Int, to neighbor: Int?) {
        guard let neighbor else { return }
        let length = Self.length(home[index] - home[neighbor])
        springs.append(.init(from: index, to: neighbor, length: max(1.05, length * 0.84)))
        degrees[index] += 1
        degrees[neighbor] += 1
    }

    private func nearestPredecessors(to index: Int) -> (first: Int?, second: Int?) {
        let p = home[index]
        // In a phyllotaxis layout, nearby predecessors sit on Fibonacci offsets.
        let gaps = [1, 2, 3, 5, 8, 13, 21, 34, 55, 89]
        var first: (id: Int?, distance: Double) = (nil, .infinity)
        var second = first
        for gap in gaps where gap <= index {
            let id = index - gap, distance = Self.lengthSquared(p - home[id])
            if distance < first.distance {
                second = first
                first = (id, distance)
            } else if distance < second.distance {
                second = (id, distance)
            }
        }
        return (first.id, second.id)
    }

    private func repel(_ i: Int, from j: Int, into forces: inout [Point]) {
        var delta = positions[i] - positions[j]
        let range = 1.78
        let squared = Self.lengthSquared(delta)
        guard squared < range * range else { return }
        if squared < 0.000001 { delta = Point(0.001, 0) }
        let distance = max(0.001, sqrt(squared))
        let overlap = range - distance
        let force = delta * (0.16 * overlap * overlap / distance)
        forces[i] += force
        forces[j] -= force
    }

    private struct Cell: Hashable {
        let x, y: Int
        init(x: Int, y: Int) { self.x = x; self.y = y }
        init(_ point: Point) {
            x = Int(floor(point.x / 1.78))
            y = Int(floor(point.y / 1.78))
        }
    }
}
