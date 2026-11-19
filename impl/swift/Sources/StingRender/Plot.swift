import OneShotUI
import Foundation
import StingProtocol

/// Explicit data and axes; never infers a metric from arbitrary resource children.
public struct Plot: Codable, Sendable {
    public var title: String?
    public var xLabel: String?
    public var yLabel: String?
    public var series: [Series]
    public init(
        title: String? = nil, xLabel: String? = nil, yLabel: String? = nil, series: [Series]
    ) {
        self.title = title
        self.xLabel = xLabel
        self.yLabel = yLabel
        self.series = series
    }
    public struct Point: Codable, Sendable {
        public var x: Double
        public var y: Double
        public init(_ x: Double, _ y: Double) {
            self.x = x
            self.y = y
        }
    }
    public struct Series: Codable, Sendable {
        public enum Style: String, Codable, Sendable { case line, scatter, bar }
        public var name: String
        public var style: Style
        public var points: [Point]
        public init(_ name: String, style: Style = .line, points: [Point]) {
            self.name = name
            self.style = style
            self.points = points
        }
    }
    public func validate() throws {
        guard series.count <= 16, series.reduce(0, { $0 + $1.points.count }) <= 20_000,
            series.flatMap(\.points).allSatisfy({ $0.x.isFinite && $0.y.isFinite })
        else {
            throw WorkspaceError.invalid(
                "A plot supports up to 16 series and 20,000 finite points.")
        }
    }
    public func draw(in rect: Rect, into list: inout DisplayList) {
        UIChart.draw(self, in: rect, into: &list)
    }
}
