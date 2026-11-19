import OneShotUI
import Foundation
import StingProtocol

/// Only the focused message expands. All tree input paths share these offsets.
public struct TreeRowsLayout: Sendable {
    public static let lineHeight = 19.0
    public let viewport: Rect
    public let count: Int
    public let scroll: Double
    public let expandedIndex: Int?
    public let lines: [String]
    public let extraHeight: Double
    public var contentHeight: Double { Double(count) * WorkspaceStyle.rowHeight + extraHeight }

    public static func metricsWidth(in viewport: Rect) -> Double {
        let budget = max(0, min(viewport.width * 0.52 - 24, viewport.width - 240))
        return budget >= 96 ? budget : 0
    }
    public static func textX(depth: Int, in viewport: Rect) -> Double {
        let metricsStart = viewport.x + viewport.width - metricsWidth(in: viewport) - 12
        let maxIndent = max(0, Int((metricsStart - viewport.x - 164) / 17))
        return viewport.x + 54 + Double(min(depth, maxIndent)) * 17
    }
    public init(
        projection: TreeProjection, index: WorkspaceIndex, selectedID: String?, in viewport: Rect,
        scroll: Double = 0, numbered: Bool = false
    ) {
        self.viewport = viewport
        count = projection.rows.count
        if let id = selectedID, let position = projection.rowIndices[id], let node = index.node(id),
            node.isChatMessage
        {
            let width = max(
                1,
                viewport.x + viewport.width - Self.metricsWidth(in: viewport) - 22
                    - Self.textX(depth: projection.rows[position].1, in: viewport) - (numbered ? 38 : 0))
            let chunks = TextTypography.chunks(
                node.displayTitle, width: width, size: 13, mono: false)
            var visible = Array(chunks.prefix(4).map(\.text))
            if chunks.count > 4, let last = visible.indices.last {
                visible[last] = visible[last].trimmingCharacters(in: .whitespacesAndNewlines) + "…"
            }
            lines = visible
            expandedIndex = position
            extraHeight = Double(max(0, visible.count - 1)) * Self.lineHeight
        } else {
            lines = []
            expandedIndex = nil
            extraHeight = 0
        }
        self.scroll = min(
            max(0, scroll.isFinite ? scroll : 0), max(0, Double(count) * WorkspaceStyle.rowHeight + extraHeight - viewport.height))
    }

    public func offset(_ index: Int) -> Double {
        Double(index) * WorkspaceStyle.rowHeight
            + ((expandedIndex.map { $0 < index } ?? false) ? extraHeight : 0)
    }

    public func row(_ index: Int, position: Double? = nil) -> Rect {
        Rect(
            viewport.x, viewport.y + (position ?? offset(index)) - scroll, viewport.width,
            WorkspaceStyle.rowHeight + (expandedIndex == index ? extraHeight : 0))
    }

    public var visibleRange: Range<Int> {
        guard viewport.height > 0, count > 0 else { return 0..<0 }
        func firstEnding(after value: Double) -> Int {
            var low = 0, high = count
            while low < high {
                let middle = (low + high) / 2
                if offset(middle + 1) <= value { low = middle + 1 } else { high = middle }
            }
            return low
        }
        let first = firstEnding(after: scroll)
        var last = firstEnding(after: scroll + viewport.height)
        if last < count, offset(last) < scroll + viewport.height { last += 1 }
        return first..<max(first, min(count, last))
    }

    public func revealing(_ index: Int) -> Double {
        guard count > 0 else { return 0 }
        let i = min(max(0, index), count - 1), top = offset(i)
        let bottom = offset(i + 1)
        let desired =
            bottom - top > viewport.height
            ? top : max(0, min(scroll, top), bottom - viewport.height)
        return min(max(0, contentHeight - viewport.height), desired)
    }
}
