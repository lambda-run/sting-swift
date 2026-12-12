import Foundation

private func subtreeIDs(
    startingAt positions: [Int], nodes: [ResourceNode], children: [String: [Int]]
) -> Set<String> {
    var result = Set<String>(), pending = positions
    while let position = pending.popLast() {
        let id = nodes[position].id
        if result.insert(id).inserted { pending.append(contentsOf: children[id] ?? []) }
    }
    return result
}

public extension WorkspaceSnapshot {
    func descendants(of id: String) -> Set<String> {
        guard nodes.contains(where: { $0.parentID == id }) else { return [] }
        var children: [String: [Int]] = [:]
        for i in nodes.indices {
            if let parent = nodes[i].parentID { children[parent, default: []].append(i) }
        }
        return subtreeIDs(startingAt: children[id] ?? [], nodes: nodes, children: children)
    }
}

/// Immutable derived data. Rebuild once per snapshot, never once per row/query.
public struct WorkspaceIndex: Sendable {
    private let nodes: [ResourceNode]
    private let positions: [String: Int]
    private let childrenByParent: [String: [Int]]
    private let aggregateSlots: [Int]
    private let totals: [Metrics]
    public let roots: [Int]
    public let localIDs: Set<String>
    public init(_ snapshot: WorkspaceSnapshot) {
        let nodes = snapshot.nodes
        self.nodes = nodes
        var positions: [String: Int] = [:], children: [String: [Int]] = [:], roots: [Int] = []
        for (i, node) in nodes.enumerated() {
            positions[node.id] = i
            if let parent = node.parentID {
                children[parent, default: []].append(i)
            } else {
                roots.append(i)
            }
        }
        self.positions = positions
        childrenByParent = children
        self.roots = roots
        localIDs = subtreeIDs(
            startingAt: nodes.indices.filter { nodes[$0].content.isLocalMachine },
            nodes: nodes, children: children)
        // Leaf aggregates already live in the immutable snapshot.
        var slots = Array(repeating: -1, count: nodes.count)
        var totals: [Metrics] = []
        var remaining = nodes.map { children[$0.id]?.count ?? 0 }
        var queue: [Int] = []
        for i in nodes.indices {
            if remaining[i] == 0 {
                queue.append(i)
            } else {
                slots[i] = totals.count
                totals.append(Metrics())
            }
        }
        var head = 0
        while head < queue.count {
            let i = queue[head], slot = slots[i]
            head += 1
            var value = nodes[i].metrics
            if slot >= 0 {
                value = Metrics.rollup(own: value, children: totals[slot])
                totals[slot] = value
            }
            guard let parent = nodes[i].parentID, let p = positions[parent] else { continue }
            totals[slots[p]].add(value)
            remaining[p] -= 1
            if remaining[p] == 0 { queue.append(p) }
        }
        for i in nodes.indices where remaining[i] > 0 { totals[slots[i]] = nodes[i].metrics }
        aggregateSlots = slots
        self.totals = totals
    }
    public func node(_ id: String?) -> ResourceNode? {
        id.flatMap { positions[$0] }.map { nodes[$0] }
    }
    public func childPositions(of id: String?) -> [Int] {
        id.flatMap { childrenByParent[$0] } ?? (id == nil ? roots : [])
    }
    public func position(of id: String) -> Int? { positions[id] }
    public func node(at position: Int) -> ResourceNode { nodes[position] }
    public func children(of id: String?) -> [ResourceNode] {
        childPositions(of: id).map { nodes[$0] }
    }
    func subtree(of id: String) -> Set<String> {
        guard let root = positions[id] else { return [] }
        return subtreeIDs(startingAt: [root], nodes: nodes, children: childrenByParent)
    }
    public func childCount(_ id: String) -> Int { childrenByParent[id]?.count ?? 0 }
    public func aggregate(_ id: String) -> Metrics {
        guard let position = positions[id] else { return Metrics() }
        let slot = aggregateSlots[position]
        return slot < 0 ? nodes[position].metrics : totals[slot]
    }
    public func ancestors(of id: String) -> [ResourceNode] {
        var result: [ResourceNode] = [], current = node(id)?.parentID, seen = Set<String>()
        while let id = current, seen.insert(id).inserted, let item = node(id) {
            result.append(item)
            current = item.parentID
        }
        return result.reversed()
    }
}

private extension Metrics {
    static func plus<T: AdditiveArithmetic>(_ a: T?, _ b: T?) -> T? {
        if let a, let b { return a + b }
        return a ?? b
    }
    mutating func add(_ other: Metrics) {
        tokens = Self.plus(tokens, other.tokens)
        tokensPerSecond = Self.plus(tokensPerSecond, other.tokensPerSecond)
        bytes = Self.plus(bytes, other.bytes)
        bytesPerSecond = Self.plus(bytesPerSecond, other.bytesPerSecond)
        cpuPercent = Self.plus(cpuPercent, other.cpuPercent)
        memoryBytes = Self.plus(memoryBytes, other.memoryBytes)
        networkBytesPerSecond = Self.plus(networkBytesPerSecond, other.networkBytesPerSecond)
        processCount = Self.plus(processCount, other.processCount)
        portCount = Self.plus(portCount, other.portCount)
        receiveBytesPerSecond = Self.plus(receiveBytesPerSecond, other.receiveBytesPerSecond)
        sendBytesPerSecond = Self.plus(sendBytesPerSecond, other.sendBytesPerSecond)
        cpuUserPercent = Self.plus(cpuUserPercent, other.cpuUserPercent)
        cpuSystemPercent = Self.plus(cpuSystemPercent, other.cpuSystemPercent)
    }
    static func rollup(own: Metrics, children: Metrics) -> Metrics {
        var value = own
        value.tokens = plus(own.tokens, children.tokens)
        value.tokensPerSecond = plus(own.tokensPerSecond, children.tokensPerSecond)
        value.bytes = plus(own.bytes, children.bytes)
        value.bytesPerSecond = plus(own.bytesPerSecond, children.bytesPerSecond)
        value.cpuPercent = own.cpuPercent ?? children.cpuPercent
        value.memoryBytes = own.memoryBytes ?? children.memoryBytes
        value.networkBytesPerSecond = own.networkBytesPerSecond ?? children.networkBytesPerSecond
        value.processCount = own.processCount ?? children.processCount
        value.portCount = own.portCount ?? children.portCount
        value.receiveBytesPerSecond = own.receiveBytesPerSecond ?? children.receiveBytesPerSecond
        value.sendBytesPerSecond = own.sendBytesPerSecond ?? children.sendBytesPerSecond
        value.cpuUserPercent = own.cpuUserPercent ?? children.cpuUserPercent
        value.cpuSystemPercent = own.cpuSystemPercent ?? children.cpuSystemPercent
        return value
    }
}
