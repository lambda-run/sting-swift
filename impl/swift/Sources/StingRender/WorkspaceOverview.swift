import OneShotUI
import Foundation
import StingProtocol

/// Facts recorded by this workspace. Parent aggregates are deliberately excluded.
public struct WorkspaceOverview: Sendable {
    public let tokens: Int?
    public let runningCommands: Int
    public let respondingModels: Int
    public let sshSessions: Int
    public let knownHosts: Int
    public let repliesByHour: [Int]
    public let cpuPercent: Double?
    public let memoryBytes: Int64?

    public init(snapshot: WorkspaceSnapshot, now: Date = Date()) {
        let nodes = snapshot.nodes.filter { !$0.isDemo }
        let replies = nodes.filter {
            if case .message(.assistant, _) = $0.content { return $0.actionCall == nil }
            return false
        }
        let reported = replies.compactMap(\.metrics.tokens).filter { $0 >= 0 }
        tokens = reported.isEmpty ? nil : reported.reduce(0) { $0 + min(Int.max - $0, $1) }
        runningCommands =
            nodes.filter {
                $0.content.kind == .process && $0.status == .running
                    && $0.execution?.isSession != true
            }.count
        respondingModels = replies.filter { $0.status == .running }.count
        let remoteIDs = Set(
            nodes.filter {
                if case .machine(let host) = $0.content { return !host.isLocal }
                return false
            }.map(\.id))
        sshSessions =
            nodes.filter {
                $0.content.kind == .process && $0.status == .running
                    && $0.execution?.isSession == true
                    && $0.execution?.targetID.map { remoteIDs.contains($0) } == true
            }.count
        knownHosts =
            Set(
                nodes.compactMap { node -> MachineAddress? in
                    if case .machine(let host) = node.content { return host }
                    return nil
                }
            ).count
        // Completion timestamps give a reply-activity chart, not a billing timeline.
        var hours = Array(repeating: 0, count: 24)
        for reply in replies where reply.status == .complete {
            let age = now.timeIntervalSince(reply.updatedAt)
            if age >= 0 && age < 86_400 { hours[23 - Int(age / 3_600)] += 1 }
        }
        repliesByHour = hours
        let local = nodes.first { $0.content.isLocalMachine }
        cpuPercent = local?.metrics.cpuPercent.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        memoryBytes = local?.metrics.memoryBytes.flatMap { $0 >= 0 ? $0 : nil }
    }
}

public enum WorkspaceOverviewLayout {
    public static let bottom = 228.0

    public static func draw(
        _ overview: WorkspaceOverview, into list: inout DisplayList, width: Double
    ) {
        let inset = SurfaceChrome.contentInset
        let gap = 10.0
        let tileWidth = max(0, (width - inset * 2 - gap * 3) / 4)
        let tiles: [(String, String, String)] = [
            (
                overview.tokens.map(MetricFormatting.count) ?? "—", "Tokens recorded",
                "This workspace"
            ),
            (
                String(overview.runningCommands), "Running commands",
                "\(overview.respondingModels) models responding"
            ),
            (String(overview.sshSessions), "SSH sessions", "Active remote shells"),
            (String(overview.knownHosts), "Known hosts", "Local and remote"),
        ]
        for (index, tile) in tiles.enumerated() {
            let x = inset + Double(index) * (tileWidth + gap)
            list.commands.append(.rounded(Rect(x, 50, tileWidth, 86), 8, .raised.opacity(0.55)))
            list.text(tile.0, x + 12, 60, tileWidth - 24, size: 22, ink: .text)
            list.text(tile.1, x + 12, 91, tileWidth - 24, size: 10, ink: .text)
            list.text(tile.2, x + 12, 112, tileWidth - 24, size: 9, ink: .muted)
        }
        let chartWidth = max(0, (width - 2 * inset) * 0.55)
        let replyCount = overview.repliesByHour.reduce(0, +)
        list.text("Reply activity · last 24h", inset, 150, chartWidth, size: 10, ink: .muted)
        list.text("\(replyCount) completed", inset, 170, chartWidth * 0.45, size: 12)
        let chart = Rect(inset + chartWidth * 0.46, 175, chartWidth * 0.54, 29)
        let peak = Double(max(1, overview.repliesByHour.max() ?? 0))
        let values = overview.repliesByHour
        list.commands.append(
            .line(
                chart.x, chart.y + chart.height, chart.x + chart.width, chart.y + chart.height, 1,
                .line))
        for i in 1..<values.count {
            let x0 = chart.x + Double(i - 1) / 23 * chart.width
            let x1 = chart.x + Double(i) / 23 * chart.width
            let y0 = chart.y + chart.height - Double(values[i - 1]) / peak * chart.height
            let y1 = chart.y + chart.height - Double(values[i]) / peak * chart.height
            list.commands.append(
                .line(x0, y0, x1, y1, 1.5, replyCount > 0 ? .accent : .muted.opacity(0.4)))
        }
        let healthX = inset + chartWidth + 24
        let healthWidth = max(0, width - inset - healthX)
        list.text("This Mac · latest metrics", healthX, 150, healthWidth, size: 10, ink: .muted)
        let cpu = overview.cpuPercent.map { MetricFormatting.decimal($0) + "% CPU" } ?? "CPU —"
        let memory =
            overview.memoryBytes.map { MetricFormatting.bytes(Double($0)) + " RAM" } ?? "RAM —"
        list.text(cpu, healthX, 170, healthWidth, size: 12)
        list.text(memory, healthX, 192, healthWidth, size: 10, ink: .muted)
        list.commands.append(
            .line(inset, bottom - 6, width - inset, bottom - 6, 1, .line.opacity(0.6)))
    }
}
