import OneShotUI
import Foundation
import StingProtocol

private enum ColumnStyle {
    static let valueSize = 10.0
    static let captionSize = 8.0
    static let captionHeight = 11.0
    static let gap = 2.0
    static let lineWidth = 1.0
    static let unavailable = "unavailable"
    static let waiting = "waiting"
}

/// A column owns its units and source; the renderer only consumes real samples.
public struct ComputedColumnRenderer {
    public init() {}

    public func draw(
        _ column: ComputedColumn, node: ResourceNode, index: WorkspaceIndex, in rect: Rect,
        into list: inout DisplayList
    ) {
        let value = column.value(on: node, index: index)
        let label = column.unit.isEmpty ? column.title : column.title + " · " + column.unit
        let caption = Rect(
            rect.x, rect.y + rect.height - ColumnStyle.captionHeight, rect.width,
            ColumnStyle.captionHeight)
        let body = Rect(
            rect.x, rect.y, rect.width,
            max(0, rect.height - ColumnStyle.captionHeight - ColumnStyle.gap))
        list.commands.append(.rightText(caption, label, ColumnStyle.captionSize, .muted, false))
        if let text = column.textValue {
            let singleLine = text.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
            list.commands.append(.rightText(body, singleLine, ColumnStyle.valueSize, .muted, false))
            return
        }
        if column.display == .sparkline, column.error == nil, column.samples.count > 1 {
            drawSamples(column.samples, in: body, into: &list)
            return
        }
        let text =
            value.map(MetricFormatting.decimal)
            ?? (column.error == nil ? ColumnStyle.waiting : ColumnStyle.unavailable)
        list.commands.append(.rightText(body, text, ColumnStyle.valueSize, .muted, true))
    }

    private func drawSamples(_ samples: [Double], in rect: Rect, into list: inout DisplayList) {
        guard rect.width > 0, rect.height > 0, let low = samples.min(), let high = samples.max(),
            low.isFinite, high.isFinite
        else { return }
        let span = high - low
        guard span.isFinite else { return }
        let points = samples.enumerated().map { offset, value in
            (
                rect.x + Double(offset) * rect.width / Double(samples.count - 1),
                rect.y + rect.height * (span > 0 ? 1 - (value - low) / span : 0.5)
            )
        }
        for (a, b) in zip(points, points.dropFirst()) {
            list.commands.append(.line(a.0, a.1, b.0, b.1, ColumnStyle.lineWidth, .accent))
        }
    }
}
