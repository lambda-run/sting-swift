import Foundation

/// Ordered presentation slots, independent of the resource's stored metrics.
public struct MetricSlots: Codable, Sendable {
    public static let maximumSlots = 6
    public var overrides: [String: [MetricColumn]] = [:]
    public init() {}
    private enum CodingKeys: String, CodingKey, CaseIterable { case overrides }
    public init(from decoder: Decoder) throws {
        try SettingsDecoding.rejectUnknownKeys(in: decoder, allowing: CodingKeys.self)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        overrides =
            try values.decodeIfPresent([String: [MetricColumn]].self, forKey: .overrides) ?? [:]
    }
    public func resolve(_ node: ResourceNode?, snapshot: WorkspaceSnapshot) -> [MetricColumn] {
        guard let node else { return [] }
        return resolve(node, metrics: snapshot.aggregate(node.id))
    }
    public func resolve(_ node: ResourceNode, metrics: Metrics) -> [MetricColumn] {
        if let selected = overrides[node.id] { return selected }
        let preferred: [MetricColumn]
        switch node.content.kind {
        case .agent, .conversation, .message:
            preferred = [.status, .cpuUser, .cpuSystem, .tps, .ram, .tokens]
        case .machine: preferred = [.download, .upload, .frequency, .cpu, .ram, .processes, .ports]
        case .process: preferred = [.status, .cpuUser, .cpuSystem, .cpu, .ram, .download, .upload]
        default: preferred = [.download, .upload, .cpu, .ram, .tps, .tokens, .processes, .ports]
        }
        let available = preferred.filter { $0 == .status || $0.number(in: metrics) != nil }
        return Array(available.prefix(Self.maximumSlots))
    }
}
public extension MetricColumn {
    func number(in m: Metrics) -> Double? {
        switch self {
        case .status: nil
        case .tokens: m.tokens.map(Double.init)
        case .tps: m.tokensPerSecond
        case .ram: m.memoryBytes.map(Double.init)
        case .cpu: m.cpuPercent
        case .bandwidth: m.networkBytesPerSecond
        case .processes: m.processCount.map(Double.init)
        case .ports: m.portCount.map(Double.init)
        case .download: m.receiveBytesPerSecond
        case .upload: m.sendBytesPerSecond
        case .cpuUser: m.cpuUserPercent
        case .cpuSystem: m.cpuSystemPercent
        case .frequency: m.cpuFrequencyHz
        }
    }
}
