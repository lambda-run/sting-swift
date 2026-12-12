import OneShotUI
import Foundation
import StingProtocol

/// Only the focused message expands. All tree input paths share these offsets.
public struct TreeRowsLayout: Sendable {
    public static let lineHeight = 20.0
    static let numberGutter = UISpacing.xl.points + UISpacing.sm.points
    static let indentStep = UISpacing.md.points
    static let labelOffset = 2 * UISpacing.md.points + UISpacing.sm.points
    static let metricGap = UISpacing.sm.points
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
    static func metricsStart(in viewport: Rect) -> Double {
        viewport.x + viewport.width - metricsWidth(in: viewport) - UISpacing.sm.points
    }
    static func visibleDepth(_ depth: Int, in viewport: Rect, numberWidth: Double) -> Int {
        let budget = metricsStart(in: viewport) - viewport.x - numberWidth - 164
        return min(depth, max(0, Int(budget / indentStep)))
    }
    static func rowLeading(in viewport: Rect, numberWidth: Double) -> Double {
        viewport.x + numberWidth + UISpacing.md.points
    }
    public static func textX(depth: Int, in viewport: Rect, numbered: Bool = false) -> Double {
        let numberWidth = numbered ? numberGutter : 0
        return rowLeading(in: viewport, numberWidth: numberWidth) + labelOffset
            + Double(visibleDepth(depth, in: viewport, numberWidth: numberWidth)) * indentStep
    }
    static func textWidth(x: Double, in viewport: Rect) -> Double {
        max(0, metricsStart(in: viewport) - x - metricGap)
    }
    public init(
        projection: TreeProjection, index: WorkspaceIndex, selectedID: String?, in viewport: Rect,
        scroll: Double = 0, numbered: Bool = false
    ) {
        if let id = selectedID, let position = projection.rowIndices[id], let node = index.node(id),
            node.isChatMessage
        {
            let x = Self.textX(depth: projection.rows[position].depth, in: viewport, numbered: numbered)
            let width = max(1, Self.textWidth(x: x, in: viewport))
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
