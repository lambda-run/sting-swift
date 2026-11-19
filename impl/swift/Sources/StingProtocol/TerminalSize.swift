import Foundation

public struct TerminalSize: Codable, Equatable, Sendable {
    public let columns: Int
    public let rows: Int
    public init(columns: Int, rows: Int) {
        self.columns = min(500, max(10, columns))
        self.rows = min(200, max(2, rows))
    }
    public static let initial = TerminalSize(columns: 100, rows: 24)
    public static func fitting(width: Double, height: Double) -> Self {
        guard width.isFinite, height.isFinite else { return .initial }
        return Self(
            columns: Int(min(500, max(10, floor((width - 32) / 7.2)))),
            rows: Int(min(200, max(2, floor((height - 36) / 20)))))
    }
}
