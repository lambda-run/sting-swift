import StingAppKit
import AppKit
import StingProtocol
import StingRender

@MainActor
final class MetricSlotsWindow: SurfaceWindowController {
    private enum Metrics {
        static let inset = SurfaceChrome.contentInset
        static let firstRowY = 92.0
        static let rowHeight = 36.0
        static let controlHeight = 36.0
        static let controlGap = 8.0
        static let iconSide = SurfaceChrome.iconSide
        static let labelInset = 30.0
    }
    private enum Copy {
        static let title = "Metric slots"
        static let hint = "Choose slots for this resource. Arrows change their order."
        static let automatic = "Use automatic slots"
        static let apply = "Apply"
    }
    let store: WorkspaceStore
    private let resourceID: String?
    private var columns: [MetricColumn]
    init(store: WorkspaceStore) throws {
        self.store = store
        resourceID = store.selectedID
        columns = store.metricSlots.resolve(store.selected, snapshot: store.snapshot)
        try super.init(title: Copy.title, width: 480, height: 640)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        list.text(Copy.hint, Metrics.inset, 62, width - 2 * Metrics.inset, size: 12, ink: .muted)
        let ordered = columns + MetricColumn.allCases.filter { !columns.contains($0) }
        let downX = width - Metrics.inset - Metrics.controlHeight
        let upX = downX - Metrics.controlGap - Metrics.controlHeight
        for (index, column) in ordered.enumerated() {
            let y = Metrics.firstRowY + Double(index) * Metrics.rowHeight
            let activeIndex = columns.firstIndex(of: column)
            let active = activeIndex != nil
            let iconY = y + (Metrics.rowHeight - Metrics.iconSide) / 2
            list.commands.append(
                .icon(
                    Rect(Metrics.inset, iconY, Metrics.iconSide, Metrics.iconSide),
                    active ? .check : .add, active ? .accent : .muted))
            list.text(
                column.title, Metrics.inset + Metrics.labelInset, y + 10,
                upX - Metrics.inset - Metrics.labelInset - 12, size: 12,
                ink: active ? .text : .muted)
            list.hits.append(
                HitRegion(
                    Rect(
                        Metrics.inset, y, upX - Metrics.inset - Metrics.controlGap,
                        Metrics.controlHeight), .toggle, column.rawValue))
            guard let activeIndex else { continue }
            orderButton(&list, x: upX, y: y, action: .up, column: column, enabled: activeIndex > 0)
            orderButton(
                &list, x: downX, y: y, action: .down, column: column,
                enabled: activeIndex + 1 < columns.count)
        }
        let footerY = height - Metrics.inset - Metrics.controlHeight
        button(
            &list, Rect(Metrics.inset, footerY, 180, Metrics.controlHeight), Copy.automatic, .auto)
        button(
            &list, Rect(width - Metrics.inset - 100, footerY, 100, Metrics.controlHeight),
            Copy.apply, .apply, primary: true)
    }
    private func orderButton(
        _ list: inout DisplayList, x: Double, y: Double, action: HitAction, column: MetricColumn,
        enabled: Bool
    ) {
        let target = Rect(x, y, Metrics.controlHeight, Metrics.controlHeight)
        button(&list, target, "", action, value: column.rawValue, enabled: enabled)
        let iconInset = (Metrics.controlHeight - Metrics.iconSide) / 2
        list.commands.append(
            .rotatedIcon(
                Rect(x + iconInset, y + iconInset, Metrics.iconSide, Metrics.iconSide),
                .chevronDown, enabled ? .text : .muted, action == .up ? .pi : 0))
    }

    override func handle(_ hit: HitRegion) {
        guard store.selectedID == resourceID else {
            close()
            return
        }
        if hit.action == .auto {
            store.setSlots(nil)
            close()
            return
        }
        if hit.action == .apply {
            store.setSlots(columns)
            close()
            return
        }
        guard let column = MetricColumn(rawValue: hit.value) else { return }
        if hit.action == .toggle {
            if columns.contains(column) {
                columns.removeAll { $0 == column }
            } else {
                columns.append(column)
            }
        } else if let index = columns.firstIndex(of: column) {
            let next = index + (hit.action == .up ? -1 : 1)
            if columns.indices.contains(next) { columns.swapAt(index, next) }
        }
        invalidate()
    }
}
