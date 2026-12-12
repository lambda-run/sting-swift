import Foundation

/// Each prefix remembers the first matching row in the displayed sort order.
public struct TreeNameTrie: Sendable {
    // Compress unbranched suffixes so long transcript titles cost one edge.
    private struct Node: Sendable {
        var label: Substring
        let firstRow: Int
        var children: [Character: Int] = [:]
    }
    private var nodes = [Node(label: "", firstRow: -1)]

    public init() {}

    public mutating func insert(_ name: String, row: Int) {
        var remaining = name.lowercased()[...]
        var parent = 0
        while let first = remaining.first {
            guard let child = nodes[parent].children[first] else {
                nodes[parent].children[first] = nodes.count
                nodes.append(Node(label: remaining, firstRow: row))
                return
            }
            let label = nodes[child].label
            let common = zip(label, remaining).prefix { $0 == $1 }.count
            remaining = remaining.dropFirst(common)
            let suffix = label.dropFirst(common)
            if let next = suffix.first {
                let branch = nodes.count
                nodes.append(Node(label: label.prefix(common), firstRow: nodes[child].firstRow,
                    children: [next: child]))
                nodes[parent].children[first] = branch
                nodes[child].label = suffix
                parent = branch
            } else {
                parent = child
            }
        }
    }

    public func firstRow(withPrefix prefix: String) -> Int? {
        var remaining = prefix.lowercased()[...]
        var parent = 0
        while let first = remaining.first {
            guard let child = nodes[parent].children[first] else { return nil }
            for character in nodes[child].label {
                guard let typed = remaining.first else { break }
                guard character == typed else { return nil }
                remaining.removeFirst()
            }
            if remaining.isEmpty { return nodes[child].firstRow }
            parent = child
        }
        return nil
    }
}

public struct TreeTypeahead: Sendable {
    private static let timeout: TimeInterval = 1
    private var lastInput: TimeInterval?
    public private(set) var prefix = ""

    public init() {}

    public func isActive(at time: TimeInterval) -> Bool {
        lastInput.map { time - $0 < Self.timeout } ?? false
    }

    public mutating func begin(at time: TimeInterval) {
        prefix = ""
        lastInput = time
    }

    public mutating func append(_ text: String, at time: TimeInterval) {
        if !isActive(at: time) { prefix = "" }
        prefix += text
        lastInput = time
    }

    public mutating func backspace(at time: TimeInterval) {
        if !prefix.isEmpty { prefix.removeLast() }
        lastInput = time
    }
}
