import OneShotUI
import Foundation
import StingProtocol

/// Only the focused message expands. All tree input paths share these offsets.
public struct TreeRowsLayout: Sendable {
    public static let lineHeight = 19.0
    private let layout: UIVirtualTree.RowLayout
    public var viewport: Rect { layout.viewport }
    public var count: Int { layout.count }
    public var scroll: Double { layout.scroll }
    public let expandedIndex: Int?
    public let lines: [String]
    public let extraHeight: Double
    public var contentHeight: Double { layout.contentHeight }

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
        layout = UIVirtualTree.RowLayout(
            count: projection.rows.count, rowHeight: WorkspaceStyle.rowHeight,
            in: viewport, scroll: scroll, expandedRow: expandedIndex, extraHeight: extraHeight)
    }
    public func offset(_ index: Int) -> Double {
        layout.offset(index)
    }
    public func row(_ index: Int, position: Double? = nil) -> Rect {
        layout.row(index, position: position)
    }
    public var visibleRange: Range<Int> { viewport.height > 0 ? layout.visibleRange : 0..<0 }
    public func revealing(_ index: Int) -> Double {
        layout.revealing(index)
    }
}
