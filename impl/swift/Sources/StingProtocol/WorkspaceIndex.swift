import Foundation

/// Immutable derived data. Rebuild once per snapshot, never once per row/query.
public struct WorkspaceIndex: Sendable {
    private let nodes: [ResourceNode]
    private let positions: [String: Int]
    private let childrenByParent: [String: [Int]]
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
        var local = Set<String>(),
            pending = nodes.indices.filter { nodes[$0].content.isLocalMachine }
        while let next = pending.popLast() {
            if local.insert(nodes[next].id).inserted {
                pending.append(contentsOf: children[nodes[next].id] ?? [])
            }
        }
        localIDs = local
        var totals = nodes.map(\.metrics), sums = Array(repeating: Metrics(), count: nodes.count)
        var remaining = nodes.map { children[$0.id]?.count ?? 0 }
        var queue = nodes.indices.filter { remaining[$0] == 0 }, head = 0
        while head < queue.count {
            let i = queue[head]
            head += 1
            totals[i] = Metrics.rollup(own: nodes[i].metrics, children: sums[i])
            guard let parent = nodes[i].parentID, let p = positions[parent] else { continue }
            sums[p].add(totals[i])
            remaining[p] -= 1
            if remaining[p] == 0 { queue.append(p) }
        }
        self.totals = totals
    }
    public func node(_ id: String?) -> ResourceNode? {
        id.flatMap { positions[$0] }.map { nodes[$0] }
    }
    public func children(of id: String?) -> [ResourceNode] {
        (id.flatMap { childrenByParent[$0] } ?? (id == nil ? roots : [])).map { nodes[$0] }
    }
    public func childCount(_ id: String) -> Int { childrenByParent[id]?.count ?? 0 }
    public func aggregate(_ id: String) -> Metrics { positions[id].map { totals[$0] } ?? Metrics() }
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
