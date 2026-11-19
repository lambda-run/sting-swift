import OneShotUI
import Foundation

/// The palette grows with its window; selected rows always remain in view.
public struct CommandPaletteLayout: Sendable {
    public static let rowHeight = 36.0
    public static let rowsTop = 108.0
    public let width: Double
    public let height: Double
    public let count: Int
    public let selected: Int
    public var search: Rect {
        Rect(SurfaceChrome.selectionInset, 56, width - 2 * SurfaceChrome.selectionInset, 40)
    }
    public var visibleCount: Int {
        max(1, Int(max(0, height - 48 - Self.rowsTop) / Self.rowHeight))
    }
    public var firstRow: Int {
        min(max(0, count - visibleCount), max(0, selected - visibleCount + 1))
    }
    public var visibleRange: Range<Int> { firstRow..<min(count, firstRow + visibleCount) }
    public init(width: Double, height: Double, count: Int, selected: Int) {
        self.width = width
        self.height = height
        self.count = max(0, count)
        self.selected = max(0, min(max(0, count - 1), selected))
    }
    public func row(_ index: Int) -> Rect {
        Rect(
            SurfaceChrome.selectionInset, Self.rowsTop + Double(index - firstRow) * Self.rowHeight,
            max(0, width - 2 * SurfaceChrome.selectionInset), Self.rowHeight)
    }
}
