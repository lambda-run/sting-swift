import OneShotUI
import Foundation
import StingProtocol

/// View ordering is independent of the hierarchy and the source workspace order.
public enum ResourceSortField: Equatable, Sendable {
    case source, name
    case metric(MetricColumn)
    public static var options: [Self] {
        [.source, .name] + MetricColumn.allCases.map { .metric($0) }
    }
    public var title: String {
        switch self {
        case .source: "Source order"
        case .name: "Name"
        case .metric(let metric):
            switch metric {
            case .status: "Status"
            case .tokens: "Tokens"
            case .tps: "Tokens per second"
            case .ram: "Memory"
            case .cpu: "CPU"
            case .bandwidth: "Bandwidth"
            case .processes: "Processes"
            case .ports: "Ports"
            case .download: "Download"
            case .upload: "Upload"
            case .cpuUser: "User CPU"
            case .cpuSystem: "System CPU"
            case .frequency: "Frequency"
            }
        }
    }
    public var isText: Bool { self == .name || self == .metric(.status) }
    public var initialDescending: Bool { !isText }
    public var detail: String {
        switch self {
        case .source: "Keep the workspace's order."
        case .name: "Compare resource names, including numbered names."
        case .metric(.status): "Compare status names."
        case .metric: "Compare measured values. Missing values stay last."
        }
    }
    public static func choices(selected: Self) -> [UIChoice] {
        options.map { UIChoice(title: $0.title, detail: $0.detail, selected: $0 == selected) }
    }
}

/// Render, wheel and keyboard navigation share the full resource viewport.
public struct ResourceListLayout: Sendable {
    public let body: Rect
    public init(in rect: Rect) {
        body = rect
    }
}
