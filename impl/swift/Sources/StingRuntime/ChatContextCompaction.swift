import Foundation
import StingProtocol

/// An extractive summary for inference. Persisted turns and provider receipts stay intact.
enum ChatContextCompaction {
    static func messages(_ history: [ModelTurn], triggerBytes: Int = 96 * 1024) -> [ModelTurn] {
        guard history.count > 2 else { return history }
        let sizes = history.map(size)
        guard sizes.reduce(0, +) > triggerBytes else { return history }

        // Cut only between complete assistant/tool exchanges. Always preserve the active request.
        let user = history.lastIndex(where: { $0.role == .user })
        var retained = Set(history.indices.filter { history[$0].role.isInstruction })
        if let user { retained.insert(user) }
        var remaining = triggerBytes * 2 / 3 - retained.reduce(0) { $0 + sizes[$1] }
        var end = history.endIndex
        while end > 0 {
            var start = end - 1
            while start > 0, history[start].role == .tool { start -= 1 }
            let group = (start..<end).filter { !retained.contains($0) }
            let cost = group.reduce(0) { $0 + sizes[$1] }
            guard end == history.endIndex || cost <= remaining else { break }
            retained.formUnion(group)
            remaining -= cost
            end = start
        }
        let older = history.indices.filter { !retained.contains($0) }
        guard let first = older.first else { return history }
        let summaryBytes = min(8192, max(64, triggerBytes / 8))
        var excerpts: [String] = [], used = 0
        // Retain the opening goal and the most recent evidence that fell outside the window.
        let order = [first] + older.dropFirst().reversed()
        for index in order {
            let turn = history[index]
            let text = excerpt(turn, limit: min(720, summaryBytes - used))
            if text.isEmpty { continue }
            if index == first { excerpts.append(text) } else { excerpts.insert(text, at: min(1, excerpts.count)) }
            used += text.utf8.count + 1
            if summaryBytes - used < 48 { break }
        }
        let digest = ModelTurn(role: .user, content:
            "Earlier conversation excerpts (\(older.count) turns compacted; quotations may be incomplete):\n"
                + excerpts.joined(separator: "\n"))
        let insertAt = min(first, user ?? first)
        var result: [ModelTurn] = []
        for index in history.indices {
            if index == insertAt { result.append(digest) }
            if retained.contains(index) { result.append(history[index]) }
        }
        return result
    }

    private static func size(_ turn: ModelTurn) -> Int {
        if turn.toolCalls.isEmpty, turn.toolResults.isEmpty, turn.providerItems == nil {
            return turn.content.utf8.count + 32
        }
        return (try? JSONEncoder().encode(turn).count) ?? turn.content.utf8.count
    }

    static func byteCount(_ turns: [ModelTurn]) -> Int {
        turns.reduce(0) { $0 + size($1) }
    }

    /// A manually selected boundary has no outstanding user request or tool exchange.
    static func completed(_ history: [ModelTurn]) -> [ModelTurn] {
        let turns = history.filter { !$0.role.isInstruction }
        guard !turns.isEmpty else { return history }
        let budget = min(8192, byteCount(turns) / 2)
        guard budget >= 160 else { return history }

        // Budget the original objective first, followed by the newest available evidence.
        var excerpts: [(Int, String)] = []
        var remaining = budget
        for i in [0] + Array(turns.indices.dropFirst().reversed()) {
            let cap = min(1024, i == 0 && turns.count > 1 ? remaining / 2 : remaining)
            guard cap >= 32 else { break }
            let line = excerpt(turns[i], limit: cap)
            excerpts.append((i, line))
            remaining -= line.utf8.count + 1
        }
        let lines = excerpts.sorted { $0.0 < $1.0 }.map { $0.1 }
        let summary = ModelTurn(role: .user, content: "Earlier conversation excerpts:\n" + lines.joined(separator: "\n"))
        let compact = history.filter { $0.role.isInstruction } + [summary]
        return byteCount(compact) < byteCount(history) ? compact : history
    }

    private static func excerpt(_ turn: ModelTurn, limit: Int) -> String {
        var text = turn.role.rawValue + ": "
        if !turn.toolCalls.isEmpty { text += turn.toolCalls.map(\.name).joined(separator: ", ") + " " }
        for result in turn.toolResults.prefix(2) {
            text += "[\(result.callID) \(result.isError ? "failed" : "returned")] "
            if let detail = result.content.string { text += String(detail.prefix(200)) + " " }
            if case .object(let fields) = result.content {
                for name in ["operationID", "resourceID", "error", "output"] {
                    if let value = fields[name]?.string { text += "\(name)=\(value.prefix(160)) " }
                }
            }
        }
        text += turn.content.prefix(limit)
        if text.utf8.count <= limit { return text }
        return String(decoding: text.utf8.prefix(max(0, limit - 5)), as: UTF8.self) + "…"
    }
}
