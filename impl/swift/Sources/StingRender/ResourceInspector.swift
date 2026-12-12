import OneShotUI
import Foundation
import StingProtocol

public struct ResourceInspectorContent: Sendable {
    public struct Key: Equatable, Sendable {
        public let resourceID: String
        let status: NodeStatus
        let metrics: Metrics
        let children: Int
        let path: String?
        let width: Double
        public init(node: ResourceNode, index: WorkspaceIndex, width: Double) {
            resourceID = node.id
            status = node.status
            metrics = index.aggregate(node.id)
            children = index.childCount(node.id)
            path = node.filePath
            self.width = max(0, width)
        }
    }
    public let key: Key
    public let rows: [UITableRow]
    public let location: String?
    public let locationLines: [(text: String, start: Int)]
    public let height: Double
    public init(key: Key) {
        self.key = key
        let m = key.metrics
        var properties: [(String, String)] = []
        if key.status != .idle { properties.append(("Status", key.status.rawValue.capitalized)) }
        if key.children > 0 { properties.append(("Items", MetricFormatting.count(key.children))) }
        if let v = m.cpuPercent { properties.append(("CPU", MetricFormatting.decimal(v) + "%")) }
        if let v = m.memoryBytes {
            properties.append(("Memory", MetricFormatting.bytes(Double(v))))
        }
        if let v = m.receiveBytesPerSecond {
            properties.append(("Download", MetricFormatting.rate(v)))
        }
        if let v = m.sendBytesPerSecond { properties.append(("Upload", MetricFormatting.rate(v))) }
        if let v = m.processCount { properties.append(("Processes", MetricFormatting.count(v))) }
        if let v = m.portCount { properties.append(("Ports", MetricFormatting.count(v))) }
        if let v = m.tokens { properties.append(("Tokens", MetricFormatting.count(v))) }
        if let v = m.tokensPerSecond {
            properties.append(("Tokens / s", MetricFormatting.decimal(v)))
        }
        if let v = m.bytes, v > 0 {
            properties.append(("Output", MetricFormatting.bytes(Double(v))))
        }
        rows = properties.map { UITableRow($0.0, [$0.0, $0.1]) }
        location = key.path
        locationLines =
            key.path.map {
                TextTypography.chunks($0, width: max(1, key.width - 32), size: 12, mono: false)
            } ?? []
        height =
            Double(rows.count) * 38 + (location == nil ? 0 : 44 + Double(locationLines.count) * 20)
            + 16
    }
    public func draw(in body: Rect, scroll: Double, paneID: String, into list: inout DisplayList) {
        guard body.width > 0, body.height > 0 else { return }
        list.commands.append(.clip(body))
        defer { list.commands.append(.unclip) }
        if rows.isEmpty, location == nil {
            UIControls.emptyState(
                "No additional details", detail: "No measurements are available yet.",
                icon: .information, in: body, into: &list)
            return
        }
        let tableHeight = Double(rows.count) * 38
        let table = Rect(
            body.x + 6, body.y, max(0, body.width - 12),
            min(body.height, max(0, tableHeight - scroll)))
        UITable.draw(
            columns: [
                .init("property", "Property", weight: 0.45),
                .init("value", "Value", weight: 0.55, trailing: true, monospaced: true),
            ],
            rows: rows, in: table, header: false, rowHeight: 38, scroll: scroll, into: &list)
        guard let location else { return }
        let y = body.y + tableHeight + 12 - scroll
        list.text("Location", body.x + 16, y, max(0, body.width - 106), size: 10, ink: .muted)
        let copy = Rect(
            body.x + max(8, body.width - 84), y - 6, min(68, max(0, body.width - 16)), 28)
        if body.contains(copy) {
            UIControls.button(
                "Copy", in: copy, variant: .ghost, action: .copyText, value: location,
                accessibilityLabel: "Copy resource location", into: &list)
        }
        var lines: [SelectableLine] = []
        for (i, line) in locationLines.enumerated() {
            let frame = Rect(body.x + 16, y + 28 + Double(i) * 20, max(0, body.width - 32), 20)
            guard frame.y + frame.height > body.y, frame.y < body.y + body.height else { continue }
            list.commands.append(.text(frame, line.text, 12, .text, false))
            lines.append(
                SelectableLine(
                    rect: frame, text: line.text, start: line.start, size: 12, mono: false))
        }
        let block = Rect(
            body.x + 16, y + 28, max(0, body.width - 32), Double(locationLines.count) * 20
        ).clipped(to: body)
        if block.width > 0, block.height > 0 {
            var document = SelectableDocument(text: location, viewport: block, lines: lines)
            document.id = paneID + ":" + key.resourceID + ":location"
            list.textDocuments.append(document)
            list.hits.append(
                HitRegion(block, .feedbackStatus, location, accessibility: .init(label: "Resource location"))
            )
        }
    }
}

public struct ResourceInspectorLayout: Sendable {
    public let heading, body, footer: Rect
    public let overflows: Bool
    public let contentHeight: Double
    public init(in rect: Rect, contentHeight: Double) {
        self.contentHeight = max(0, contentHeight)
        let headerHeight = min(66, max(0, rect.height))
        heading = Rect(rect.x, rect.y, rect.width, headerHeight)
        overflows = contentHeight > max(0, rect.height - headerHeight)
        let footerHeight = overflows ? min(36, max(0, rect.height - headerHeight)) : 0
        body = Rect(
            rect.x, rect.y + headerHeight, rect.width,
            max(0, rect.height - headerHeight - footerHeight))
        footer = Rect(rect.x, body.y + body.height, rect.width, footerHeight)
    }
    public func clampedScroll(_ proposed: Double) -> Double {
        min(max(0, proposed.isFinite ? proposed : 0), max(0, contentHeight - body.height))
    }
    public func drawScrollControls(scroll: Double, paneID: String, into list: inout DisplayList) {
        guard overflows, footer.height >= 30, footer.width >= 100 else { return }
        let offset = clampedScroll(scroll), maximum = max(0, contentHeight - body.height)
        list.commands.append(
            .line(footer.x + 8, footer.y, footer.x + footer.width - 8, footer.y, 0.5, .line))
        list.text(
            offset >= maximum ? "End of details" : "More details", footer.x + 16, footer.y + 10,
            max(0, footer.width - 100), size: 10, ink: .muted)
        UIControls.button(
            "", in: Rect(footer.x + footer.width - 76, footer.y + 2, 30, 32), variant: .ghost,
            state: offset <= 0 ? .disabled : .normal, icon: .arrowDown, iconRotation: .pi,
            action: .inspectorUp, value: paneID, accessibilityLabel: "Scroll resource details up",
            into: &list)
        UIControls.button(
            "", in: Rect(footer.x + footer.width - 40, footer.y + 2, 30, 32), variant: .ghost,
            state: offset >= maximum ? .disabled : .normal, icon: .arrowDown,
            action: .inspectorDown, value: paneID,
            accessibilityLabel: "Scroll resource details down", into: &list)
        UIControls.scrollIndicator(
            in: body, contentHeight: contentHeight, scroll: offset, into: &list)
    }
}
