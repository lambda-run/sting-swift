import Foundation

/// A numeric reading with explicit source units and a canonical dimensional view.
/// Stable IDs identify semantics; sharing a dimension does not make process and
/// port counts, or CPU frequency and event rates, the same metric.
public struct MetricReport: Codable, Equatable, Sendable {
    public let id: String
    public let value: Double
    public let unit: String
    public let quantity: MetricQuantity
    public let canonicalUnit: String
    public init(id: String, value: Double, unit: MetricUnit) throws {
        self.id = id
        self.value = value
        self.unit = unit.symbol
        quantity = try MetricQuantity(value, unit: unit)
        canonicalUnit = quantity.canonicalUnit
    }
}

public extension MetricColumn {
    /// Unit of `number(in:)`, before conversion to canonical quantities.
    var measurementUnit: MetricUnit? {
        switch self {
        case .status: nil
        case .tokens: .tokens
        case .tps: .tokensPerSecond
        case .ram: .bytes
        case .cpu, .cpuUser, .cpuSystem: .percent
        case .bandwidth, .download, .upload: .bytesPerSecond
        case .processes, .ports: .count
        case .frequency: .hertz
        }
    }
    func quantity(in metrics: Metrics) -> MetricQuantity? {
        guard let value = number(in: metrics), let unit = measurementUnit else { return nil }
        return try? MetricQuantity(value, unit: unit)
    }
}

public extension Metrics {
    /// Missing readings stay absent; invalid/non-finite readings are not reported
    /// as zero. Existing Codable fields and their source units stay unchanged.
    var reports: [MetricReport] {
        var readings: [MetricReport] = []
        func append(_ id: String, _ value: Double?, _ unit: MetricUnit) {
            if let value, let report = try? MetricReport(id: id, value: value, unit: unit) {
                readings.append(report)
            }
        }
        append("tokens", tokens.map(Double.init), .tokens)
        append("tokensPerSecond", tokensPerSecond, .tokensPerSecond)
        append("bytes", bytes.map(Double.init), .bytes)
        append("bytesPerSecond", bytesPerSecond, .bytesPerSecond)
        append("cpuPercent", cpuPercent, .percent)
        append("memoryBytes", memoryBytes.map(Double.init), .bytes)
        append("networkBytesPerSecond", networkBytesPerSecond, .bytesPerSecond)
        append("processCount", processCount.map(Double.init), .count)
        append("portCount", portCount.map(Double.init), .count)
        append("receiveBytesPerSecond", receiveBytesPerSecond, .bytesPerSecond)
        append("sendBytesPerSecond", sendBytesPerSecond, .bytesPerSecond)
        append("cpuUserPercent", cpuUserPercent, .percent)
        append("cpuSystemPercent", cpuSystemPercent, .percent)
        append("cpuFrequencyHz", cpuFrequencyHz, .hertz)
        return readings
    }
}
