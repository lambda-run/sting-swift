import Foundation

private enum ColumnPolicy {
    static let maximumIDBytes = 64
    static let maximumTitleLength = 80
    static let maximumUnitLength = 24
    static let maximumScriptBytes = 8192
    static let intervalSeconds = 1.0...3600.0
    static let idSeparators: Set<Character> = ["_", "-"]
    static let nul: Character = "\0"
    static let invalidIdentity = "Invalid column identity, title or unit."
    static let invalidCollector =
        "A collector needs a machine, a bounded script and a 1–3600 second interval."
    static let missingSource = "Choose the descendant column to sum."
}

/// Open column IDs and units; built-in counters are one source, not the schema.
public struct ComputedColumn: Codable, Equatable, Sendable {
    public enum Scope: String, Codable, Sendable { case resource, subtree }
    public enum Display: String, Codable, Sendable { case number, sparkline, text }
    public enum Source: Codable, Equatable, Sendable {
        case metric(column: MetricColumn, scope: Scope)
        case sum(columnID: String)
        case collector(machineID: String, script: String, intervalSeconds: Double)
        case text(value: String)
    }
    public static let maximumPerResource = 12
    public static let historyLimit = 120
    public let id: String
    public let title: String
    public let unit: String
    public let source: Source
    public let display: Display
    public var samples: [Double] = []
    public var error: String?
    public var textSample: String?
    public static let maximumTextBytes = 4096

    public init(id: String, title: String, unit: String, source: Source, display: Display = .number)
    {
        self.id = id
        self.title = title
        self.unit = unit
        self.source = source
        self.display = display
    }
    private enum CodingKeys: String, CodingKey {
        case id, title, unit, source, display, samples, error, textSample
    }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        unit = try values.decode(String.self, forKey: .unit)
        source = try values.decode(Source.self, forKey: .source)
        display = try values.decodeIfPresent(Display.self, forKey: .display) ?? .number
        samples = Array(
            (try values.decodeIfPresent([Double].self, forKey: .samples) ?? []).suffix(
                Self.historyLimit))
        error = try values.decodeIfPresent(String.self, forKey: .error)
        textSample = try values.decodeIfPresent(String.self, forKey: .textSample)
        try validate()
    }
    public func validate() throws {
        guard !id.isEmpty, id.utf8.count <= ColumnPolicy.maximumIDBytes,
            id.allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber || ColumnPolicy.idSeparators.contains($0))
            }),
            !title.isEmpty, title.count <= ColumnPolicy.maximumTitleLength,
            unit.count <= ColumnPolicy.maximumUnitLength
        else {
            throw WorkspaceError.invalid(ColumnPolicy.invalidIdentity)
        }
        if let textSample, textSample.utf8.count > Self.maximumTextBytes {
            throw WorkspaceError.invalid("Column text exceeds 4096 bytes.")
        }
        if display == .text, !unit.isEmpty {
            throw WorkspaceError.invalid("Text columns cannot have numeric units.")
        }
        if display == .text {
            switch source {
            case .metric, .sum:
                throw WorkspaceError.invalid("Text display requires text or a collector source.")
            default: break
            }
        }
        switch source {
        case .text(let value):
            guard value.utf8.count <= Self.maximumTextBytes, !value.contains(ColumnPolicy.nul),
                unit.isEmpty, display != .sparkline
            else {
                throw WorkspaceError.invalid(
                    "Text columns need bounded text, no units or sparkline.")
            }
        case .collector(let machineID, let script, let interval):
            guard !machineID.isEmpty, !script.isEmpty,
                script.utf8.count <= ColumnPolicy.maximumScriptBytes,
                !script.contains(ColumnPolicy.nul), interval.isFinite,
                ColumnPolicy.intervalSeconds.contains(interval)
            else {
                throw WorkspaceError.invalid(ColumnPolicy.invalidCollector)
            }
        case .sum(let columnID):
            guard !columnID.isEmpty else {
                throw WorkspaceError.invalid(ColumnPolicy.missingSource)
            }
        case .metric(let metric, _):
            if let requested = resolvedUnit, let source = metric.measurementUnit,
                requested.dimension != source.dimension
            {
                throw WorkspaceError.invalid(
                    "The column unit has different dimensions from its source metric.")
            }
        }
    }
    public func value(on node: ResourceNode, index: WorkspaceIndex) -> Double? {
        guard display != .text else { return nil }
        switch source {
        case .text: return nil
        case .collector: return error == nil ? samples.last.flatMap { $0.isFinite ? $0 : nil } : nil
        case .metric(let column, let scope):
            let metrics = scope == .resource ? node.metrics : index.aggregate(node.id)
            guard let source = column.measurementUnit, let value = column.number(in: metrics),
                value.isFinite
            else { return nil }
            guard let target = resolvedUnit else { return value }
            return try? MetricQuantity(value, unit: source).value(in: target)
        case .sum(let columnID):
            // Sum source readings once; skip intermediate rollups to avoid double counting.
            var pending = index.children(of: node.id), seen = Set<String>(), values: [Double] = []
            while let child = pending.popLast() {
                guard seen.insert(child.id).inserted else { continue }
                pending.append(contentsOf: index.children(of: child.id))
                guard let column = child.computedColumns?.first(where: { $0.id == columnID }) else {
                    continue
                }
                let raw: Double?
                switch column.source {
                case .collector: raw = column.error == nil ? column.samples.last : nil
                case .metric(_, .resource): raw = column.value(on: child, index: index)
                case .text, .sum, .metric(_, .subtree): continue
                }
                guard let raw, raw.isFinite else { continue }
                if let source = column.resolvedUnit, let target = resolvedUnit {
                    guard let converted = try? MetricQuantity(raw, unit: source).value(in: target)
                    else { continue }
                    values.append(converted)
                } else if column.unit == unit {
                    values.append(raw)
                }
            }
            let total = values.reduce(0, +)
            return values.isEmpty || !total.isFinite ? nil : total
        }
    }

    public var textValue: String? {
        guard error == nil else { return nil }
        if case .text(let value) = source { return value }
        return display == .text ? textSample : nil
    }

    /// A missing display label on an existing built-in source does not change
    /// its dimension. Blank sums keep legacy raw-label aggregation because
    /// their source dimension cannot be determined from the definition alone.
    private var resolvedUnit: MetricUnit? {
        if unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            switch source {
            case .text: return nil
            case .metric(let column, _): return column.measurementUnit
            case .sum: return nil
            case .collector: return .ratio
            }
        }
        return try? MetricUnit.parse(unit)
    }

    /// Canonical dimensional reading for reporting. Opaque custom units remain
    /// visible as raw columns, without inventing a physical interpretation.
    public func report(on node: ResourceNode, index: WorkspaceIndex) -> MetricReport? {
        guard let value = value(on: node, index: index), let parsed = resolvedUnit else {
            return nil
        }
        return try? MetricReport(id: id, value: value, unit: parsed)
    }
}
