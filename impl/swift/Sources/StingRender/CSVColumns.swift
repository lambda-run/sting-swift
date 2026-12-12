import Foundation

struct CSVColumns: Codable, Sendable {
    static let widthLimits = 64.0...1_200.0
    static func clampedWidth(_ width: Double) -> Double {
        min(widthLimits.upperBound, max(widthLimits.lowerBound, width))
    }

    let offsets: [Double]

    init(count: Int, available: Double, widths: [Int: Double]) {
        let standard = max(148, available / Double(max(1, count)))
        var offsets = [0.0]
        offsets.reserveCapacity(count + 1)
        var position = 0.0
        for column in 0..<count {
            let width =
                widths[column].flatMap { $0.isFinite ? Self.clampedWidth($0) : nil } ?? standard
            position += width
            offsets.append(position)
        }
        self.offsets = offsets
    }

    var contentWidth: Double { offsets.last ?? 0 }
    func width(_ column: Int) -> Double { offsets[column + 1] - offsets[column] }

    func column(at position: Double) -> Int {
        var lower = 0, upper = offsets.count - 2
        while lower < upper {
            let middle = (lower + upper) / 2
            if offsets[middle + 1] <= position { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }
}

public struct CSVColumnDivider: Codable, Equatable, Sendable {
    public let column: Int
    public let rect: Rect
    public let x, width: Double

    public func resizedWidth(by delta: Double) -> Double {
        CSVColumns.clampedWidth(width + delta)
    }
}
