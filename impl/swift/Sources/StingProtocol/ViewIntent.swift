import Foundation

/// An explicit offline shortcut. Natural-language requests go to the model's column tools.
private enum ColumnShortcut {
    static let prefix = "columns "
    static let aliases: [MetricColumn: Set<String>] = [
        .cpu: ["cpu"], .ram: ["ram", "memory"], .bandwidth: ["bandwidth", "bw", "bbw"],
        .processes: ["processes", "procs"], .ports: ["ports"], .tps: ["tps", "throughput"],
        .tokens: ["tokens"], .status: ["status"], .download: ["download", "rx"],
        .upload: ["upload", "tx"], .cpuUser: ["user"], .cpuSystem: ["system"],
        .frequency: ["frequency", "ghz"],
    ]
}

public enum SlotValueType: String, Codable, Sendable {
    case enumeration, integer, decimal, bytes, rate, text, resource
}
public struct SlotDefinition: Codable, Sendable {
    public let id: String
    public let title: String
    public let valueType: SlotValueType
    public let unit: String?
    public init(id: String, title: String, valueType: SlotValueType, unit: String? = nil) {
        self.id = id
        self.title = title
        self.valueType = valueType
        self.unit = unit
    }
    public var typeLabel: String { unit ?? valueType.rawValue }
}
public enum MetricColumn: String, Codable, CaseIterable, Sendable {
    case status, tokens, tps, ram, cpu, bandwidth, processes, ports, download, upload, cpuUser,
        cpuSystem, frequency
    public var title: String {
        switch self {
        case .status: "STATUS"
        case .tokens: "TOKENS"
        case .tps: "TOK/S"
        case .ram: "RAM"
        case .cpu: "CPU"
        case .bandwidth: "BANDWIDTH"
        case .processes: "PROCS"
        case .ports: "PORTS"
        case .download: "DOWNLOAD"
        case .upload: "UPLOAD"
        case .cpuUser: "USER CPU"
        case .cpuSystem: "SYSTEM CPU"
        case .frequency: "FREQUENCY"
        }
    }
    public var definition: SlotDefinition {
        let type: SlotValueType
        let unit: String?
        switch self {
        case .status:
            type = .enumeration
            unit = nil
        case .tokens:
            type = .integer
            unit = "tokens"
        case .tps:
            type = .rate
            unit = "tokens/s"
        case .ram:
            type = .bytes
            unit = nil
        case .cpu, .cpuUser, .cpuSystem:
            type = .decimal
            unit = "percent"
        case .bandwidth, .download, .upload:
            type = .rate
            unit = "bytes/s"
        case .frequency:
            type = .decimal
            unit = "Hz"
        case .processes, .ports:
            type = .integer
            unit = "count"
        }
        return SlotDefinition(id: rawValue, title: title, valueType: type, unit: unit)
    }
}
public struct ViewIntent: Codable, Sendable {
    public enum Action: String, Codable, Sendable { case setColumns = "set_columns" }
    public enum Scope: String, Codable, Sendable { case selected }
    public let action: Action
    public let scope: Scope
    public let columns: [MetricColumn]
    public init(columns: [MetricColumn]) {
        action = .setColumns
        scope = .selected
        self.columns = columns
    }
    public static func parse(_ text: String) -> ViewIntent? {
        let text = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(ColumnShortcut.prefix) else { return nil }
        let words = Set(text.components(separatedBy: CharacterSet.alphanumerics.inverted))
        let columns = MetricColumn.allCases.filter {
            !(ColumnShortcut.aliases[$0] ?? []).isDisjoint(with: words)
        }
        return columns.isEmpty ? nil : ViewIntent(columns: columns)
    }
    public func validate() throws {
        guard action == .setColumns, scope == .selected, !columns.isEmpty,
            columns.count <= MetricColumn.allCases.count, Set(columns).count == columns.count
        else {
            throw WorkspaceError.invalid("Invalid view intent")
        }
    }
}
