import Foundation
import OneShotUI
import StingProtocol

/// Historical request facts, independent of the currently selected model.
public struct MessageRunSummary: Sendable {
    public let rows: [(String, String)]
    public let outputRate: Double?
    public let model: String
    public let requests: Int
    public var text: String { rows.map { "\($0.0): \($0.1)" }.joined(separator: "\n") }
    public static func supports(_ node: ResourceNode) -> Bool {
        if case .message(.assistant, _) = node.content {
            return node.actionCall == nil && node.participant == nil
        }
        return false
    }
    public init(_ node: ResourceNode) {
        var records: [ConnectionUsage] = [], positions: [String: Int] = [:]
        for record in node.connectionUsage ?? [] {
            if let i = positions[record.requestID] { records[i] = record }
            else { positions[record.requestID] = records.count; records.append(record) }
        }
        requests = records.count
        var models: [String] = []
        for name in records.compactMap(\.modelID) + [node.modelID].compactMap({ $0 })
        where !name.isEmpty && !models.contains(name) { models.append(name) }
        model = models.isEmpty ? "Not recorded" : models.joined(separator: ", ")
        func total(_ key: KeyPath<ConnectionUsage, Int?>) -> Int? {
            guard !records.isEmpty else { return nil }
            var sum = 0
            for record in records {
                guard let value = record[keyPath: key], value >= 0 else { return nil }
                sum += min(Int.max - sum, value)
            }
            return sum
        }
        let input = total(\.inputTokens), output = total(\.outputTokens)
        let measured = !records.isEmpty && records.allSatisfy { $0.seconds.isFinite && $0.seconds >= 0 }
        let seconds = measured ? records.reduce(0) { $0 + $1.seconds } : 0
        if let output, seconds.isFinite, seconds > 0 {
            outputRate = Double(output) / seconds
        } else if node.status == .running, let rate = node.metrics.tokensPerSecond,
            rate.isFinite, rate >= 0 {
            outputRate = rate
        } else { outputRate = nil }
        let count: (Int?) -> String = { $0.map(MetricFormatting.count) ?? "Not recorded" }
        rows = [
            ("Requested model", model),
            ("Connection", node.modelProviderID ?? "Not recorded"),
            ("Status", node.status.rawValue.capitalized),
            ("Output speed", outputRate.map { String(format: "%.1f tok/s", $0) } ?? "Not recorded"),
            ("Input tokens", count(input)),
            ("Output tokens", count(output)),
            ("Total tokens", count(input.flatMap { i in output.map { i + min(Int.max - i, $0) } } ?? node.metrics.tokens)),
            ("Request time", measured && seconds.isFinite ? String(format: "%.2f s", seconds) : "Not recorded"),
            ("Requests", records.isEmpty ? "Not recorded" : String(records.count)),
            ("Speed basis", "Output tokens ÷ total request time, including wait time and reported reasoning tokens."),
        ]
    }
}

public struct MessageContextRegion: Codable, Sendable {
    public var rect: Rect
    public var viewport: Rect
    public var target: String
}

public enum MessageContextMenu {
    public enum Action: String, Sendable { case copy, info, pin, open, edit, delete, followUp, branch }
    public struct Item: Sendable {
        public let title: String
        public let action: Action
        public var enabled = true
    }
    public static func items(for node: ResourceNode) -> [Item] {
        var items: [Item] = [.init(title: "Copy message", action: .copy)]
        if MessageRunSummary.supports(node) {
            items.append(.init(title: "Model info…", action: .info))
        }
        if node.content.kind == .message, node.actionCall == nil {
            items.append(.init(title: "Ask follow-up…", action: .followUp))
            items.append(.init(title: "Branch from here…", action: .branch, enabled: node.status != .running))
        }
        items.append(.init(title: "Open in pane", action: .open))
        if ChatPin.supports(node) {
            items.append(.init(title: node.chatPin?.isPinned == true ? "Unpin output" : "Pin output",
                action: .pin))
        }
        if node.content.kind == .message, node.actionCall == nil, node.participant == nil {
            items.append(.init(title: "Edit message…", action: .edit, enabled: node.status != .running))
            items.append(.init(title: "Delete message…", action: .delete, enabled: node.status != .running))
        }
        return items
    }
}

public enum MessageRunDetails {
    public static func registerContext(
        _ node: ResourceNode, owner: PaneControlTarget?, in rect: Rect, viewport: Rect,
        into list: inout DisplayList
    ) {
        guard let owner, ChatPin.supports(node) else { return }
        if list.messageContextRegions == nil { list.messageContextRegions = [] }
        list.messageContextRegions?.append(.init(rect: rect.clipped(to: viewport), viewport: viewport,
            target: PaneControlTarget(owner.paneID, node.id).encoded))
    }
    private static func wrappedRows(_ summary: MessageRunSummary, width: Double) -> [[String]] {
        summary.rows.map {
            TextTypography.chunks($0.1, width: max(1, width - 148), size: 12, mono: false).map(\.text)
        }
    }
    public static func scrollOffset(_ proposed: Double, summary: MessageRunSummary, panel: Rect) -> Double {
        let height = wrappedRows(summary, width: panel.width).reduce(0) { $0 + max(30, Double($1.count) * 18 + 12) }
        return min(max(0, proposed), max(0, height - max(0, panel.height - 88)))
    }
    public static func draw(
        _ node: ResourceNode, target: String, anchor: Rect, viewport: Rect, scroll: Double,
        into list: inout DisplayList
    ) {
        let summary = MessageRunSummary(node), width = min(440, max(0, viewport.width - 16))
        let lines = wrappedRows(summary, width: width)
        let height = lines.reduce(88.0) { $0 + max(30, Double($1.count) * 18 + 12) }
        let panel = UIFloatingLayout(anchor: anchor, width: width, height: height,
            viewport: viewport, side: .left).rect
        list.hits.append(HitRegion(Rect(0, 0, list.width, list.height), .messageRunClose, accessibilityHidden: true))
        list.commands.append(.backdrop(panel, 12, 1))
        list.commands.append(.rounded(panel, 12, .panel))
        list.commands.append(.roundedStroke(panel.inset(0.5), 12, 1, .line))
        list.hits.append(HitRegion(panel, .messageRunSurface, target,
            accessibilityLabel: "Model run details. " + summary.text, accessibilityRole: .group))
        list.text("Model run", panel.x + 16, panel.y + 14, max(0, panel.width - 62), size: 14)
        UIControls.button("", in: Rect(panel.x + panel.width - 38, panel.y + 6, 30, 30),
            variant: .ghost, icon: .close, action: .messageRunClose,
            accessibilityLabel: "Close model run details", into: &list)
        let body = Rect(panel.x + 12, panel.y + 44, max(0, panel.width - 24), max(0, panel.height - 88))
        let offset = scrollOffset(scroll, summary: summary, panel: panel)
        var y = body.y - offset
        list.commands.append(.clip(body))
        for (i, row) in summary.rows.enumerated() {
            let h = max(30, Double(lines[i].count) * 18 + 12)
            if y + h > body.y, y < body.y + body.height {
                list.text(row.0, body.x + 4, y + 6, 110, size: 12, ink: .muted)
                for (j, line) in lines[i].enumerated() {
                    list.text(line, body.x + 120, y + 6 + Double(j) * 18,
                        max(0, body.width - 124), size: 12)
                }
            }
            y += h
        }
        list.commands.append(.unclip)
        UIControls.scrollIndicator(in: body, contentHeight: height - 88, scroll: offset, into: &list)
        UIControls.button("Copy details", in: Rect(panel.x + 12, panel.y + panel.height - 36, 108, 28),
            variant: .ghost, action: .copyText, value: summary.text, into: &list)
    }
}
