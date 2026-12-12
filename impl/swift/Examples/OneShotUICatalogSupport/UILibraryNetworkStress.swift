import Foundation
import OneShotUI
import StingRender

/// Stable contiguous IDs form neighborhoods of 32 and communities of 32 neighborhoods.
/// Links at aggregate levels are the bridges between the corresponding underlying groups.
public struct UILibraryNetworkStress: Sendable {
    public static let maximum = 1_000_000
    public static let sizes = Array(sequence(first: 10) { count in
        count < maximum ? min(maximum, count * 2) : nil
    })

    private typealias Layer = UILibraryNetworkForceLayer
    private typealias Point = SIMD2<Double>
    public static let neighborhoodSize = 32
    private static let branching = neighborhoodSize
    static let communitySize = branching * branching
    private static let communitySpacing = 3_700.0
    private static let neighborhoodSpacing = 175.0
    private static let nodeSpacing = 24.0
    private static let branchBudget = 48
    private static let colors: [Ink] = [.accent, .success, .warning, .syntaxNumber, .syntaxString]

    private typealias Target = UILibraryNetworkDrag.Target
    private enum Branch: Hashable, Sendable { case community(Int), neighborhood(Int) }

    private enum Level {
        case communities, neighborhoods, nodes
    }

    private struct VisiblePlan {
        let level: Level
        let communities: [Int]
        var neighborhoods: [Int] = []
    }

    private struct Camera: Sendable {
        var center: Point
        var scale: Double
    }

    private struct Grab: Sendable {
        let target: Target
        let token: UInt64
        let origin: Point
        let offset: Point
        var position: Point

        var branch: Branch? {
            switch target {
            case .community(let id): .community(id)
            case .neighborhood(let id): .neighborhood(id)
            case .node: nil
            }
        }

        func interaction(pinned: Bool) -> UILibraryNetworkDrag {
            UILibraryNetworkDrag(token: token, target: target,
                origin: origin, position: position, pinned: pinned)
        }
    }

    public private(set) var count: Int
    public private(set) var seed: UInt64
    public private(set) var selected: Int?
    private var aggregate: Layer
    private var local: [Branch: Layer] = [:]
    private var editedBranches: [Branch] = []
    private var stepping: Set<Branch> = []
    private var smallGraphBounds: Rect?
    private var camera: Camera?
    private var grab: Grab?
    private var dragToken: UInt64 = 0
    private var groupOffsets: [Branch: Point] = [:]
    private var simulation: UILibraryNetworkSimulationSnapshot?
    private var simulatedBounds: Rect?
    private var isPreparingMetal = false
    private var isMetalUnavailable = false
    public private(set) var metalDrag: UILibraryNetworkDrag?
    public private(set) var releasedMetalDrags: [UILibraryNetworkDrag] = []
    private var lastStep = -Double.infinity
    private var stepsRemaining = 100

    public init(count: Int, seed: UInt64 = 1) {
        let count = min(Self.maximum, max(1, count))
        self.count = count
        self.seed = seed
        aggregate = Layer(count: Self.groupCount(count, size: Self.communitySize), seed: seed)
        updateSmallGraphBounds()
    }

    public var linkCount: Int {
        Self.links(aggregate.positions.count)
            + Self.linksInGroups(Self.groupCount(count, size: Self.branching))
            + Self.linksInGroups(count)
    }

    public var physicsBodyCount: Int {
        if let simulation, simulation.count == count, simulation.seed == seed { return count }
        let representatives = count > Self.communitySize ? aggregate.positions.count : 0
        return stepping.reduce(representatives) { total, branch in
            if case .community = branch, count <= Self.branching { return total }
            return total + (local[branch]?.positions.count ?? 0)
        }
    }
    public var isDraggingNode: Bool { grab != nil }

    public mutating func resize(to count: Int) {
        self.count = min(Self.maximum, max(1, count))
        aggregate.resize(to: Self.groupCount(self.count, size: Self.communitySize))
        if let selected, selected >= self.count { self.selected = nil }
        if let grab, grab.target.firstNode >= self.count { self.grab = nil }
        if let metalDrag, metalDrag.target.firstNode >= self.count { self.metalDrag = nil }
        releasedMetalDrags.removeAll { $0.target.firstNode >= self.count }
        groupOffsets = groupOffsets.filter { branchCount($0.key) > 0 }
        for branch in Array(local.keys) {
            let amount = branchCount(branch)
            if amount == 0 { local.removeValue(forKey: branch) }
            else { local[branch]?.resize(to: amount) }
        }
        editedBranches.removeAll { local[$0] == nil }
        stepping = stepping.filter { local[$0] != nil }
        updateSmallGraphBounds()
        stepsRemaining = 100
    }

    public mutating func shuffle(seed: UInt64) {
        self.seed = seed
        aggregate = Layer(count: aggregate.positions.count, seed: seed)
        local.removeAll(keepingCapacity: true)
        editedBranches.removeAll(keepingCapacity: true)
        stepping.removeAll(keepingCapacity: true)
        grab = nil
        metalDrag = nil
        releasedMetalDrags.removeAll(keepingCapacity: true)
        groupOffsets.removeAll(keepingCapacity: true)
        simulation = nil
        simulatedBounds = nil
        updateSmallGraphBounds()
        stepsRemaining = 100
    }

    public mutating func fit() { camera = nil }

    public mutating func pan(dx: Double, dy: Double, in body: Rect) {
        guard dx.isFinite, dy.isFinite, dx != 0 || dy != 0 else { return }
        var view = viewport(in: body)
        view.center -= Point(dx, dy) / view.scale
        camera = view
    }

    public mutating func zoom(by factor: Double, x: Double, y: Double, in body: Rect) {
        guard factor.isFinite, factor > 0 else { return }
        var view = viewport(in: body)
        let next = max(0.00025, min(8, view.scale * factor))
        let point = Point(x, y) - Self.midpoint(body)
        view.center += point * (1 / view.scale - 1 / next)
        view.scale = next
        camera = view
    }

    public mutating func select(_ index: Int?, revealIn body: Rect? = nil) {
        selected = index.flatMap { (0..<count).contains($0) ? $0 : nil }
        if let selected, let body {
            let point = worldPoint(selected)
            camera = Camera(center: point, scale: max(viewport(in: body).scale, 0.84))
        }
    }

    public func point(for index: Int, in body: Rect) -> (x: Double, y: Double) {
        let point = screen(worldPoint(index), viewport(in: body), body)
        return (point.x, point.y)
    }

    public func hit(x: Double, y: Double, in body: Rect) -> Int? {
        guard plot(body).contains(x, y) else { return nil }
        let view = viewport(in: body), plan = visiblePlan(body, view)
        guard plan.level == .nodes else { return nil }
        return hitNode(Point(x, y), plan: plan, view: view, body: body)
    }

    private func hitNode(_ cursor: Point, plan: VisiblePlan, view: Camera, body: Rect) -> Int? {
        var best: Int?
        var distance = Double.infinity
        for neighborhood in plan.neighborhoods {
            let first = neighborhood * Self.branching, key = Branch.neighborhood(neighborhood)
            guard hasNodeGeometry(neighborhood) else { continue }
            let layer = local[key] ?? makeLayer(key)
            for index in layer.positions.indices {
                let id = first + index
                let delta = screen(worldPoint(id), view, body) - cursor
                let squared = Layer.lengthSquared(delta)
                let radius = nodeDiameter(id: id, degree: layer.degrees[index], scale: view.scale) / 2 + 3
                if squared <= radius * radius, squared < distance { distance = squared; best = id }
            }
        }
        return best
    }

    public mutating func inspect(x: Double, y: Double, in body: Rect) {
        guard plot(body).contains(x, y) else { return }
        let view = viewport(in: body)
        let plan = visiblePlan(body, view)
        switch dragTarget(at: Point(x, y), plan: plan, view: view, body: body) {
        case .node(let index): select(index)
        case .community(let id):
            camera = Camera(center: communityPoint(id), scale: max(0.065, view.scale * 2))
        case .neighborhood(let id):
            camera = Camera(center: neighborhoodPoint(id), scale: min(8, max(0.72, view.scale * 2)))
        case nil:
            if plan.level == .nodes { select(nil) }
        }
    }

    @discardableResult
    public mutating func beginNodeDrag(x: Double, y: Double, in body: Rect, group: Bool = false) -> Bool {
        guard !isPreparingMetal, plot(body).contains(x, y) else { return false }
        let view = viewport(in: body)
        let plan = visiblePlan(body, view)
        guard var target = dragTarget(at: Point(x, y), plan: plan, view: view, body: body)
        else { return false }
        if case .node(let index) = target {
            selected = index
            if group { target = .neighborhood(index / Self.branching) }
        } else {
            selected = nil
        }
        camera = view
        let origin: Point
        switch target {
        case .node(let index):
            materialize(.neighborhood(index / Self.branching))
            origin = worldPoint(index)
        case .neighborhood(let id):
            origin = neighborhoodPoint(id)
        case .community(let id):
            origin = communityPoint(id)
        }
        let cursor = world(Point(x, y), view, body)
        dragToken &+= 1
        let drag = Grab(target: target, token: dragToken,
            origin: origin, offset: origin - cursor, position: origin)
        grab = drag
        stepsRemaining = 100
        return true
    }

    public mutating func dragNode(x: Double, y: Double, in body: Rect) {
        guard var grab, x.isFinite, y.isFinite else { return }
        let position = world(Point(x, y), viewport(in: body), body) + grab.offset
        if let branch = grab.branch, !usesMetalPositions {
            groupOffsets[branch, default: .zero] += position - grab.position
        }
        grab.position = position
        self.grab = grab
        metalDrag = grab.interaction(pinned: true)
        if case .node(let index) = grab.target {
            for branch in [Branch.community(index / Self.communitySize), .neighborhood(index / Self.branching)] {
                editedBranches.removeAll { $0 == branch }
                editedBranches.append(branch)
            }
            if editedBranches.count > 32 { editedBranches.removeFirst(editedBranches.count - 32) }
            if !usesMetalPositions { pinGrabbedNode() }
        }
        stepsRemaining = 100
    }

    public mutating func endNodeDrag() {
        if let grab, metalDrag?.token == grab.token {
            let release = grab.interaction(pinned: false)
            metalDrag = release
            if usesMetalPositions { releasedMetalDrags.append(release) }
        }
        grab = nil
    }

    public mutating func prepareMetalPresentation() {
        isMetalUnavailable = false
        isPreparingMetal = true
    }

    public mutating func useCPUPhysics() {
        simulation = nil
        simulatedBounds = nil
        acknowledgeMetalDrags()
        isPreparingMetal = false
        isMetalUnavailable = true
    }

    public mutating func acknowledgeMetalDrags() {
        releasedMetalDrags.removeAll(keepingCapacity: true)
    }

    public mutating func applyMetalSnapshot(_ snapshot: UILibraryNetworkSimulationSnapshot) {
        guard snapshot.seed == seed, snapshot.count == count else { return }
        simulation = snapshot
        isPreparingMetal = false
        var low = Point(repeating: .infinity)
        var high = -low
        for range in snapshot.communities {
            low = Point(min(low.x, Double(range.x)), min(low.y, Double(range.y)))
            high = Point(max(high.x, Double(range.z)), max(high.y, Double(range.w)))
        }
        if low.x.isFinite, low.y.isFinite, high.x.isFinite, high.y.isFinite {
            let padding = Self.nodeSpacing * 1.75
            simulatedBounds = Rect(low.x - padding, low.y - padding,
                high.x - low.x + 2 * padding, high.y - low.y + 2 * padding)
        }
    }

    public func metalDetailGroups(in body: Rect) -> [Int] {
        let plan = visiblePlan(body, viewport(in: body))
        guard plan.level == .nodes else { return [] }
        return plan.neighborhoods
    }

    private var usesMetalPositions: Bool { simulation != nil && simulation?.seed == seed }

    public func metalTopology() throws -> UILibraryNetworkSimulationData {
        typealias Link = UILibraryNetworkSimulationData.Link
        // Seeded topology is independent of both the viewport and the current simulation step.
        let groupCount = Self.groupCount(count, size: Self.branching)
        let start = Layer(count: Self.groupCount(count, size: Self.communitySize), seed: seed)
        var homes = Array(repeating: SIMD2<Float>.zero, count: count)
        var edges: [(a: UInt32, b: UInt32)] = []
        edges.reserveCapacity(linkCount)
        func appendLinks(_ layer: Layer, first: Int, stride: Int) {
            for spring in layer.springs {
                edges.append((UInt32(first + spring.from * stride), UInt32(first + spring.to * stride)))
            }
        }
        for community in start.positions.indices {
            try Task.checkCancellation()
            let parent = makeLayer(.community(community))
            let first = community * Self.branching
            let center = start.positions[community] * Self.communitySpacing
            for i in parent.positions.indices {
                let group = first + i
                guard group < groupCount else { break }
                let leaf = makeLayer(.neighborhood(group))
                let origin = center + parent.positions[i] * Self.neighborhoodSpacing
                for j in leaf.positions.indices {
                    homes[group * Self.branching + j] = SIMD2<Float>(origin + leaf.positions[j] * Self.nodeSpacing)
                }
                appendLinks(leaf, first: group * Self.branching, stride: 1)
            }
            appendLinks(parent, first: community * Self.communitySize, stride: Self.branching)
        }
        appendLinks(start, first: 0, stride: Self.communitySize)
        var offsets = Array(repeating: UInt32(0), count: count + 1)
        for edge in edges {
            offsets[Int(edge.a) + 1] += 1
            offsets[Int(edge.b) + 1] += 1
        }
        for index in 1...count { offsets[index] += offsets[index - 1] }
        var cursors = offsets
        var links = Array(repeating: Link(node: 0, restLength: 0), count: Int(offsets[count]))
        for edge in edges {
            let a = Int(edge.a), b = Int(edge.b)
            let delta = homes[b] - homes[a]
            let length = max(14, sqrt(delta.x * delta.x + delta.y * delta.y) * 0.84)
            links[Int(cursors[a])] = Link(node: edge.b, restLength: length)
            links[Int(cursors[b])] = Link(node: edge.a, restLength: length)
            cursors[a] += 1
            cursors[b] += 1
        }
        return UILibraryNetworkSimulationData(homes: homes, offsets: offsets, links: links)
    }

    /// Advance a fixed-step solver once per 60 Hz interval. Only the aggregate and
    /// the branches relevant to the camera allocate state. Offscreen leaves remain implicit.
    @discardableResult
    public mutating func advance(in body: Rect, at time: Double, reducedMotion: Bool = false) -> Bool {
        guard !usesMetalPositions, !isPreparingMetal, time.isFinite, body.width > 0, body.height > 22
        else { return false }
        let plan = visiblePlan(body, viewport(in: body))
        var wanted = Set<Branch>()
        if plan.level != .communities {
            wanted.formUnion(plan.communities.map(Branch.community))
        }
        if plan.level == .nodes {
            wanted.formUnion(plan.neighborhoods.map(Branch.neighborhood))
        }
        if case .node(let grabbed)? = grab?.target {
            wanted.insert(.neighborhood(grabbed / Self.branching))
            wanted.insert(.community(grabbed / Self.communitySize))
        }
        stepping = wanted
        for key in Array(local.keys) where !wanted.contains(key) && !editedBranches.contains(key) {
            local.removeValue(forKey: key)
        }
        for key in wanted where local[key] == nil {
            materialize(key)
            stepsRemaining = max(stepsRemaining, 45)
        }
        guard stepsRemaining > 0 || grab != nil else { return false }
        guard time - lastStep >= 1.0 / 60 - 0.0015 else { return !reducedMotion }
        lastStep = time
        if count > Self.communitySize {
            let bridge = grab.flatMap { drag -> (index: Int, offset: Point)? in
                if case .node(let index) = drag.target, index.isMultiple(of: Self.communitySize) {
                    let group = index / Self.communitySize
                    return (group, (drag.position - communityPoint(group)) / Self.communitySpacing)
                }
                return nil
            }
            let pinned: Int?
            if case .community(let id)? = grab?.target { pinned = id } else { pinned = nil }
            aggregate.step(pinned: pinned, bridge: bridge)
        }
        for case .community(let id) in wanted {
            if grab?.branch == .community(id) { continue }
            let bridge = grab.flatMap { drag -> (index: Int, offset: Point)? in
                guard case .node(let index) = drag.target, index.isMultiple(of: Self.branching),
                    index / Self.communitySize == id else { return nil }
                let neighborhood = index / Self.branching
                return (neighborhood % Self.branching, (drag.position - neighborhoodPoint(neighborhood)) / Self.neighborhoodSpacing)
            }
            let pinned: Int?
            if case .neighborhood(let group)? = grab?.target, group / Self.branching == id {
                pinned = group % Self.branching
            } else {
                pinned = nil
            }
            local[.community(id)]?.step(pinned: pinned, bridge: bridge)
        }
        pinGrabbedNode()
        for case .neighborhood(let id) in wanted {
            if grab?.branch == .neighborhood(id) || grab?.branch == .community(id / Self.branching) { continue }
            let pinned: Int?
            if case .node(let node)? = grab?.target, node / Self.branching == id {
                pinned = node % Self.branching
            } else {
                pinned = nil
            }
            local[.neighborhood(id)]?.step(pinned: pinned)
        }
        stepsRemaining = reducedMotion ? 0 : max(0, stepsRemaining - 1)
        return !reducedMotion && (stepsRemaining > 0 || grab != nil)
    }

    public func draw(id: String, in body: Rect, into list: inout DisplayList) {
        guard body.width > 0, body.height > 0 else { return }
        let view = viewport(in: body), plan = visiblePlan(body, view)
        var marks = Array(repeating: [UIBatchMark](), count: Self.colors.count)
        var selectedMark: (outer: UIBatchMark, core: UIBatchMark, color: Int)?
        let neighbors = selected.map(connectedNodes) ?? []
        func mark(_ point: Point, diameter: Double, color: Int, opacity: Double = 1) {
            if contains(body, point, padding: diameter / 2) {
                marks[color].append(UIBatchMark(point.x, point.y, diameter, opacity: opacity))
            }
        }
        func markGroup(_ branch: Branch, color: Int) {
            let geometry = groupMark(branch, view: view, body: body)
            let held = grab?.branch == branch
            mark(geometry.center, diameter: geometry.diameter * 1.85, color: color, opacity: held ? 0.48 : 0.15)
            mark(geometry.center, diameter: geometry.diameter, color: color, opacity: 0.96)
        }

        list.fill(body, .background)
        list.commands.append(.clip(plot(body)))
        // These bridge edges remain visible at every tier and follow the aggregate solver.
        for edge in aggregate.springs {
            let from = screen(communityBridgePoint(edge.from, level: plan.level), view, body)
            let to = screen(communityBridgePoint(edge.to, level: plan.level), view, body)
            let active = plan.level == .nodes
                && (selected == edge.from * Self.communitySize || selected == edge.to * Self.communitySize)
            drawEdge(from, to, using: active ? .text.opacity(0.82)
                : .muted.opacity(plan.level == .communities ? 0.48 : 0.30), in: body, into: &list)
        }
        switch plan.level {
        case .communities:
            for id in plan.communities {
                markGroup(.community(id), color: color(for: id))
            }
        case .neighborhoods, .nodes:
            for id in plan.communities {
                let key = Branch.community(id)
                let layer = local[key] ?? makeLayer(key)
                for edge in layer.springs {
                    let fromID = id * Self.branching + edge.from, toID = id * Self.branching + edge.to
                    let from = screen(neighborhoodBridgePoint(fromID, level: plan.level), view, body)
                    let to = screen(neighborhoodBridgePoint(toID, level: plan.level), view, body)
                    let active = plan.level == .nodes
                        && (selected == fromID * Self.branching || selected == toID * Self.branching)
                    drawEdge(from, to, using: active ? .text.opacity(0.82)
                        : .muted.opacity(plan.level == .nodes ? 0.34 : 0.49), in: body, into: &list)
                }
            }
            for id in plan.neighborhoods {
                let color = color(for: id)
                if plan.level == .neighborhoods || !hasNodeGeometry(id) {
                    markGroup(.neighborhood(id), color: color)
                    continue
                }
                let movingGroup = grab?.branch == .neighborhood(id) || grab?.branch == .community(id / Self.branching)
                let key = Branch.neighborhood(id)
                let layer = local[key] ?? makeLayer(key)
                let first = id * Self.branching
                let points = layer.positions.indices.map { screen(worldPoint(first + $0), view, body) }
                for edge in layer.springs {
                    let active = selected == first + edge.from || selected == first + edge.to
                    drawEdge(points[edge.from], points[edge.to],
                        using: active ? .text.opacity(0.82) : Self.colors[color].opacity(0.36),
                        in: body, into: &list)
                }
                for (index, point) in points.enumerated() {
                    let node = first + index
                    let size = nodeDiameter(id: node, degree: layer.degrees[index], scale: view.scale)
                    let tint = nodeColor(id: node, neighborhoodColor: color)
                    if selected == node {
                        selectedMark = (UIBatchMark(point.x, point.y, size + 4),
                            UIBatchMark(point.x, point.y, size), tint)
                    }
                    if movingGroup || neighbors.contains(node) {
                        mark(point, diameter: size + 6, color: tint, opacity: 0.40)
                    }
                    mark(point, diameter: size, color: tint,
                        opacity: selected == nil || movingGroup || neighbors.contains(node) ? 1 : 0.67)
                }
            }
        }
        // Marks use the shared Metal batch renderer. Layer halos and cores keep
        // clusters recognizable at a distance without hiding the bridges.
        for color in marks.indices where !marks[color].isEmpty {
            list.commands.append(.marks(marks[color], .circle, Self.colors[color]))
        }
        if let selectedMark {
            list.commands.append(.marks([selectedMark.outer], .circle, .text))
            list.commands.append(.marks([selectedMark.core], .circle, Self.colors[selectedMark.color]))
        }
        list.commands.append(.unclip)

        let level: String
        switch plan.level {
        case .communities: level = "Communities"
        case .neighborhoods: level = "Neighborhoods"
        case .nodes: level = selected.map { "Node \(($0 + 1).formatted()) · \(neighbors.count) neighbors" } ?? "Nodes"
        }
        list.fill(Rect(body.x, body.y + body.height - 22, body.width, 22), .background.opacity(0.9))
        let backend = isPreparingMetal ? "Preparing Metal" : usesMetalPositions ? "Metal"
            : isMetalUnavailable ? "CPU fallback" : "CPU"
        let bodies = isPreparingMetal ? "" : " · \(physicsBodyCount.formatted()) physics bodies"
        list.text("\(backend)\(bodies) · \(count.formatted()) nodes · \(linkCount.formatted()) links · \(level)",
            body.x + 8, body.y + body.height - 20, max(0, body.width - 16), size: 10, ink: .muted)
        list.hits.append(HitRegion(body, .choose, id,
            accessibility: .init(label: "Network stress canvas, " + level)))
    }

    private func visiblePlan(_ body: Rect, _ view: Camera) -> VisiblePlan {
        let communityPadding = Self.neighborhoodSpacing * 9 * view.scale
        let grabbedCommunity = grab.map { $0.target.firstNode / Self.communitySize }
        let detachedCommunities: Set<Int> = usesMetalPositions ? [] : Set(groupOffsets.keys.compactMap { branch in
            guard case .neighborhood(let id) = branch,
                contains(body, screen(neighborhoodPoint(id), view, body), padding: 12)
            else { return nil }
            return id / Self.branching
        })
        let communities = aggregate.positions.indices.filter {
            $0 == grabbedCommunity || detachedCommunities.contains($0) || (
                usesMetalPositions && intersectsMetalBounds(simulation?.communities, index: $0, in: body, view: view))
                || contains(body, screen(communityPoint($0), view, body), padding: max(12, communityPadding))
        }
        if count > Self.communitySize, (view.scale < 0.015 || communities.count > Self.branchBudget) {
            return VisiblePlan(level: .communities, communities: communities)
        }

        let groupCount = Self.groupCount(count, size: Self.branching)
        let neighborhoodPadding = Self.nodeSpacing * 9 * view.scale
        let grabbedNeighborhood = grab.map { $0.target.firstNode / Self.branching }
        let neighborhoods = communities.flatMap { id in
            let start = id * Self.branching
            return (start..<min(groupCount, start + Self.branching)).filter {
                $0 == grabbedNeighborhood || (
                    usesMetalPositions && intersectsMetalBounds(simulation?.neighborhoods, index: $0, in: body, view: view))
                    || contains(body, screen(neighborhoodPoint($0), view, body), padding: max(12, neighborhoodPadding))
            }
        }
        let showNodes = count <= 384 || (view.scale >= 0.24 && neighborhoods.count <= Self.branchBudget)
        return VisiblePlan(level: showNodes ? .nodes : .neighborhoods,
            communities: communities, neighborhoods: neighborhoods)
    }

    private func intersectsMetalBounds(_ bounds: [SIMD4<Float>]?, index: Int, in body: Rect, view: Camera) -> Bool {
        guard let bounds, bounds.indices.contains(index) else { return false }
        let box = bounds[index]
        let low = screen(Point(Double(box.x), Double(box.y)), view, body)
        let high = screen(Point(Double(box.z), Double(box.w)), view, body)
        return high.x >= body.x - 12 && low.x <= body.x + body.width + 12
            && high.y >= body.y - 12 && low.y <= body.y + body.height + 12
    }

    private func center(_ bounds: [SIMD4<Float>]?, index: Int) -> Point? {
        guard usesMetalPositions, let bounds, bounds.indices.contains(index) else { return nil }
        let box = bounds[index]
        return Point(Double(box.x + box.z) / 2, Double(box.y + box.w) / 2)
    }

    private mutating func materialize(_ key: Branch) {
        if local[key] == nil { local[key] = makeLayer(key) }
    }

    private mutating func pinGrabbedNode() {
        guard let grab, case .node(let index) = grab.target else { return }
        let neighborhood = index / Self.branching
        let localPoint = (grab.position - neighborhoodPoint(neighborhood)) / Self.nodeSpacing
        local[.neighborhood(neighborhood)]?.move(index % Self.branching, to: localPoint)
    }

    private func makeLayer(_ key: Branch) -> Layer { Layer(count: branchCount(key), seed: branchSeed(key)) }

    private func branchCount(_ key: Branch) -> Int {
        switch key {
        case .community(let id):
            return min(Self.branching, max(0, Self.groupCount(count, size: Self.branching) - id * Self.branching))
        case .neighborhood(let id):
            return min(Self.branching, max(0, count - id * Self.branching))
        }
    }

    private func branchSeed(_ key: Branch) -> UInt64 {
        switch key {
        case .community(let id): Layer.mix(seed ^ UInt64(id) &* 2)
        case .neighborhood(let id): Layer.mix(seed ^ (UInt64(id) &* 2 &+ 1))
        }
    }

    private func communityPoint(_ id: Int) -> Point {
        center(simulation?.communities, index: id)
            ?? (aggregate.positions[id] * Self.communitySpacing + (groupOffsets[.community(id)] ?? .zero))
    }

    private func neighborhoodPoint(_ id: Int) -> Point {
        if let position = center(simulation?.neighborhoods, index: id) { return position }
        let community = id / Self.branching, index = id % Self.branching
        let key = Branch.community(community)
        let point = local[key]?.positions[index] ?? Layer.anchor(index, seed: branchSeed(key))
        return communityPoint(community) + point * Self.neighborhoodSpacing + (groupOffsets[.neighborhood(id)] ?? .zero)
    }

    private func worldPoint(_ id: Int) -> Point {
        let neighborhood = id / Self.branching, index = id % Self.branching
        if usesMetalPositions {
            if let positions = simulation?.detail[neighborhood], positions.indices.contains(index) {
                return Point(positions[index])
            }
            if let position = center(simulation?.neighborhoods, index: neighborhood) { return position }
        }
        let key = Branch.neighborhood(neighborhood)
        let point = local[key]?.positions[index] ?? Layer.anchor(index, seed: branchSeed(key))
        return neighborhoodPoint(neighborhood) + point * Self.nodeSpacing
    }

    private func viewport(in body: Rect) -> Camera {
        if let camera { return camera }
        if let bounds = simulatedBounds ?? smallGraphBounds {
            let scale = max(0.00025, min(1.3,
                min((body.width - 24) / bounds.width, (body.height - 46) / bounds.height)))
            return Camera(center: Point(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2), scale: scale)
        }
        let spacing: Double
        let groups: Int
        if count <= Self.branching { spacing = Self.nodeSpacing; groups = count }
        else if count <= Self.communitySize {
            spacing = Self.neighborhoodSpacing
            groups = Self.groupCount(count, size: Self.branching)
        } else { spacing = Self.communitySpacing; groups = aggregate.positions.count }
        let extent = max(110, (sqrt(Double(max(0, groups - 1))) + 1.5) * spacing * 2)
        let scale = max(0.00025, min(1.3, (min(body.width, body.height - 22) - 22) / extent))
        return Camera(center: .zero, scale: scale)
    }

    private mutating func updateSmallGraphBounds() {
        guard count <= 384 else { smallGraphBounds = nil; return }
        var minimum = Point(Double.infinity, Double.infinity)
        var maximum = -minimum
        for id in 0..<count {
            let neighborhood = id / Self.branching
            let base = Layer.anchor(neighborhood, seed: branchSeed(.community(0))) * Self.neighborhoodSpacing
            let node = base + Layer.anchor(id % Self.branching, seed: branchSeed(.neighborhood(neighborhood)))
                * Self.nodeSpacing
            minimum = Point(min(minimum.x, node.x), min(minimum.y, node.y))
            maximum = Point(max(maximum.x, node.x), max(maximum.y, node.y))
        }
        // Leave headroom for the first few solver steps while recentering the graph.
        let padding = Self.nodeSpacing * 1.75
        smallGraphBounds = Rect(minimum.x - padding, minimum.y - padding,
            maximum.x - minimum.x + 2 * padding, maximum.y - minimum.y + 2 * padding)
    }

    private func plot(_ body: Rect) -> Rect {
        Rect(body.x, body.y, body.width, max(0, body.height - 22))
    }

    private func screen(_ world: Point, _ view: Camera, _ body: Rect) -> Point {
        Self.midpoint(body) + (world - view.center) * view.scale
    }

    private func world(_ screen: Point, _ view: Camera, _ body: Rect) -> Point {
        view.center + (screen - Self.midpoint(body)) / view.scale
    }

    private func contains(_ rect: Rect, _ p: Point, padding: Double) -> Bool {
        p.x >= rect.x - padding && p.y >= rect.y - padding
            && p.x <= rect.x + rect.width + padding && p.y <= rect.y + rect.height + padding
    }

    private func hasNodeGeometry(_ neighborhood: Int) -> Bool {
        !usesMetalPositions || simulation?.detail[neighborhood] != nil
    }

    private func dragTarget(at cursor: Point, plan: VisiblePlan, view: Camera, body: Rect) -> Target? {
        if plan.level == .nodes, let node = hitNode(cursor, plan: plan, view: view, body: body) {
            return .node(node)
        }
        let branches: [Branch]
        switch plan.level {
        case .communities: branches = plan.communities.map(Branch.community)
        case .neighborhoods: branches = plan.neighborhoods.map(Branch.neighborhood)
        case .nodes: branches = plan.neighborhoods.filter { !hasNodeGeometry($0) }.map(Branch.neighborhood)
        }
        var best: Branch?
        var nearest = Double.infinity
        for branch in branches {
            let mark = groupMark(branch, view: view, body: body)
            let distance = Layer.lengthSquared(mark.center - cursor)
            let radius = mark.diameter / 2 + 3
            if distance <= radius * radius, distance < nearest {
                nearest = distance
                best = branch
            }
        }
        switch best {
        case .community(let id): return .community(id)
        case .neighborhood(let id): return .neighborhood(id)
        case nil: return nil
        }
    }

    private func groupMark(_ branch: Branch, view: Camera, body: Rect) -> (center: Point, diameter: Double) {
        switch branch {
        case .community(let id):
            let members = min(Self.communitySize, count - id * Self.communitySize)
            return (screen(communityPoint(id), view, body),
                groupDiameter(members, spacing: Self.communitySpacing, view: view))
        case .neighborhood(let id):
            return (screen(neighborhoodPoint(id), view, body),
                groupDiameter(branchCount(branch), spacing: Self.neighborhoodSpacing, view: view))
        }
    }

    private func drawEdge(_ a: Point, _ b: Point, using ink: Ink, in rect: Rect, into list: inout DisplayList) {
        guard max(a.x, b.x) >= rect.x, min(a.x, b.x) <= rect.x + rect.width,
            max(a.y, b.y) >= rect.y, min(a.y, b.y) <= rect.y + rect.height else { return }
        list.commands.append(.line(a.x, a.y, b.x, b.y, 0.9, ink))
    }

    private func color(for community: Int) -> Int {
        Int(Layer.mix(UInt64(community)) % UInt64(Self.colors.count))
    }

    private func groupDiameter(_ members: Int, spacing: Double, view: Camera) -> Double {
        let ratio = min(1, sqrt(Double(max(0, members))) / 32)
        return max(2.5, min(16, spacing * view.scale * (0.36 + 0.52 * ratio)))
    }

    private func nodeColor(id: Int, neighborhoodColor: Int) -> Int {
        let hash = Layer.mix(seed &+ UInt64(id))
        return hash.isMultiple(of: 4)
            ? (neighborhoodColor + 1 + Int((hash >> 6) % 3)) % Self.colors.count : neighborhoodColor
    }

    private func nodeDiameter(id: Int, degree: Int, scale: Double) -> Double {
        let hash = Layer.mix(seed ^ UInt64(id))
        let variation = Double(hash & 0xff) / 255 * 0.55
        let weight = 0.54 + variation + min(0.9, Double(degree) * 0.135)
        let base = max(4.5, min(11, Self.nodeSpacing * 0.44 * scale))
        return min(20, base * weight)
    }

    private func communityBridgePoint(_ id: Int, level: Level) -> Point {
        switch level {
        case .communities: communityPoint(id)
        case .neighborhoods: neighborhoodPoint(id * Self.branching)
        case .nodes: worldPoint(id * Self.communitySize)
        }
    }

    private func neighborhoodBridgePoint(_ id: Int, level: Level) -> Point {
        level == .nodes ? worldPoint(id * Self.branching) : neighborhoodPoint(id)
    }

    private func connectedNodes(_ id: Int) -> Set<Int> {
        func links(in layer: Layer, index: Int, first: Int, stride: Int, into result: inout Set<Int>) {
            for edge in layer.springs {
                if edge.from == index { result.insert(first + edge.to * stride) }
                if edge.to == index { result.insert(first + edge.from * stride) }
            }
        }
        var result = Set<Int>()
        let leaf = id % Self.branching
        let neighborhood = id / Self.branching
        let community = id / Self.communitySize
        let key = Branch.neighborhood(neighborhood)
        links(in: local[key] ?? makeLayer(key), index: leaf,
            first: neighborhood * Self.branching, stride: 1, into: &result)
        if leaf == 0 {
            let key = Branch.community(community)
            links(in: local[key] ?? makeLayer(key), index: neighborhood % Self.branching,
                first: community * Self.communitySize, stride: Self.branching, into: &result)
        }
        if id.isMultiple(of: Self.communitySize) {
            links(in: aggregate, index: community, first: 0, stride: Self.communitySize, into: &result)
        }
        return result
    }

    private static func midpoint(_ body: Rect) -> Point { Point(body.x + body.width / 2, body.y + (body.height - 22) / 2) }

    private static func groupCount(_ count: Int, size: Int) -> Int { (count + size - 1) / size }
    private static func links(_ n: Int) -> Int { max(0, n - 1) + max(0, n - 1) / 5 }
    private static func linksInGroups(_ n: Int) -> Int { (n / branching) * links(branching) + links(n % branching) }
}
