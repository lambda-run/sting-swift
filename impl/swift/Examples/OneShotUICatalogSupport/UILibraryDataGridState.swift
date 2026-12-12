import StingRender
import Foundation
@testable import OneShotUI

/// Actual source specimens, mounted lazily only when their readable body first
/// enters the viewport. Routine catalog measurement never creates large rows.
public struct UILibraryDataGridState: Sendable {
    public enum Kind: String, Sendable { case basic, large, server }
    public static func id(for kind: Kind) -> String {
        switch kind {
        case .basic: return "data.gridBasic"
        case .large: return "data.grid50k"
        case .server: return "data.gridServer"
        }
    }
    public let kind: Kind
    public private(set) var height = 0.0, lastTime = 0.0, descriptionLines: [String] = [],
        metricRevision = 0
    public private(set) var view: UIDataGridView?, provider: UIDataGridServer?
    private struct MeasurementKey: Sendable, Equatable {
        let width, viewportWidth: Double
        let coarse: Bool
    }
    private var unmountedMeasurementKey: MeasurementKey?, unmountedGridHeight = 0.0
    private let deferLargeGrid: Bool
    private let searchClock: (@Sendable () -> Double)?
    private var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), contentY = 76.0,
        descriptionWidth = -1.0, coarse = false, available = false, reducedMotion = false,
        pending: [UIDataGridView.Effect] = [], mounted = true
    public init(
        kind: Kind = .large, searchClock: (@Sendable () -> Double)? = nil, deferLargeGrid: Bool = false
    ) {
        self.deferLargeGrid = deferLargeGrid
        self.kind = kind
        self.searchClock = searchClock
    }
    public var id: String { Self.id(for: kind) }
    public var model: UIDataGrid? { view?.model }
    public var fields: [UIDataGridView.Field] { view?.visible == true ? view?.fields ?? [] : [] }
    public var overlayPanels: [Rect] { view?.overlayPanels ?? [] }
    public var isCapturing: Bool { view?.isCapturing ?? false }
    public var isAnimating: Bool { view?.isAnimating ?? false }
    public var nextDeadline: Double? {
        mounted ? [view?.nextDeadline, provider?.nextDeadline].compactMap { $0 }.min() : nil
    }
    public var title: String {
        kind == .basic
            ? "Data grid" : kind == .large ? "Data grid · 50k rows" : "Data grid · server mode"
    }
    public var caption: String {
        kind == .basic
            ? "Filter as Bricks, Text or Scratch-style Blocks (all in sync), search every cell ripgrep-style, group rows with totals, sort, resize columns, shift-click row ranges, double-click a cell to edit (on touch: tap it, then tap again or its pencil)."
            : kind == .large
                ? "Fifty thousand generated rows, virtualised: only visible rows are drawn, so scrolling, sorting and filtering stay smooth. ID and Customer are pinned left and MRR right; Seats is hidden. Open Columns to show, hide, pin or reorder, or drag a header."
                : "Sorting, the filter builder, search and paging all round-trip through a fake API (250–650 ms latency): the grid only emits what changed. Switch to infinite scroll, or make requests fail to see the error and Retry. Select a page, then “Select all” to select across every page."
    }
    func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    func providerHeight(width: Double, coarse: Bool) -> Double {
        guard kind == .server else { return 0 }
        let h = coarse ? 36.0 : 28.0
        return width < 340 ? h * 2 + 36 : width < 620 ? h + 32 : h + 12
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, viewportWidth >= 0 else {
            return 0
        }
        self.coarse = coarse
        if descriptionWidth != width {
            descriptionWidth = width
            descriptionLines = TextTypography.chunks(
                caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        let gridHeight: Double
        if var view {
            gridHeight = view.measure(width: width, viewportWidth: viewportWidth, coarse: coarse)
            self.view = view
        } else {
            // Offscreen preparation reuses the outer measurement's scalar. In
            // particular, the authored basic filter never rebuilds its query
            // inside the catalog's nested draw/snapshot scopes.
            let key = MeasurementKey(width: width, viewportWidth: viewportWidth, coarse: coarse)
            if unmountedMeasurementKey == key {
                gridHeight = unmountedGridHeight
            } else {
                gridHeight = measureUnmounted(
                    width: width, viewportWidth: viewportWidth, coarse: coarse)
                unmountedMeasurementKey = key
                unmountedGridHeight = gridHeight
            }
        }
        height = contentY + providerHeight(width: width, coarse: coarse) + gridHeight + 20
        return height
    }
    @inline(never) private func measureUnmounted(width: Double, viewportWidth: Double, coarse: Bool)
        -> Double
    {
        // Large rows remain lazy. Basic's small authored projection supplies its
        // exact initial filter chrome and natural row height, once per geometry.
        var options = UIDataGrid.Options()
        options.maxHeight = kind == .large ? 440 : 380
        options.server = kind == .server
        options.pageSize = kind == .server ? 50 : 0
        options.groupable = kind == .large ? ["status", "plan", "country"] : []
        var grid =
            kind == .basic
            ? UIDataGridFixtures.basic(searchClock: searchClock)
            : UIDataGrid(columns: UIDataGridFixtures.bigColumns, options: options)
        if kind == .server { grid.setServerStatus(loading: true, error: nil, total: 0) }
        var template = UIDataGridView(model: grid, id: id)
        let natural = template.measure(width: width, viewportWidth: viewportWidth, coarse: coarse)
        return natural + (kind == .large ? 440 - min(440, (coarse ? 44 : 38) + 100) : 0)
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard mounted, accepts(time), UIDataGridLayout.valid(body), UIDataGridLayout.valid(viewport)
        else { return }
        self.body = body
        self.viewport = viewport
        self.coarse = coarse
        self.available = available
        self.reducedMotion = reducedMotion
        lastTime = time
        let readable = body.clipped(to: viewport)
        if view == nil, available, readable.width > 0, readable.height > 0 {
            if kind == .basic {
                view = .init(model: UIDataGridFixtures.basic(searchClock: searchClock), id: id)
            } else if kind == .large {
                if !deferLargeGrid {
                    view = .init(model: UIDataGridFixtures.big(searchClock: searchClock), id: id)
                }
            } else {
                let server = UIDataGridFixtures.server(at: time, searchClock: searchClock)
                provider = server
                view = .init(model: server.grid, id: id)
            }
        }
        if var server = provider {
            if let view { server.grid = view.model }
            _ = server.advance(to: time)
            provider = server
            view?.model = server.grid
            collectProvider()
        }
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        let top = body.y + contentY + providerHeight(width: body.width, coarse: coarse)
        view?.prepare(
            in: Rect(body.x, top, body.width, max(0, height - (top - body.y) - 20)),
            viewport: viewport, at: time, available: available, reducedMotion: reducedMotion,
            coarse: coarse)
        // A provider acknowledgment can change row height or loading state.
        if collect() {
            view?.prepare(
                in: Rect(body.x, top, body.width, max(0, height - (top - body.y) - 20)),
                viewport: viewport, at: time, available: available, reducedMotion: reducedMotion,
                coarse: coarse)
        }
    }
    /// Capture only the inputs needed to build the initial row indexes off the UI thread.
    public var largeGridPreparation: (@Sendable () -> UIDataGridView)? {
        let readable = body.clipped(to: viewport)
        guard mounted, available, deferLargeGrid, kind == .large, view == nil,
            readable.width > 0, readable.height > 0 else { return nil }
        return { [searchClock, id, width = body.width, viewportWidth = viewport.width, coarse] in
            var view = UIDataGridView(model: UIDataGridFixtures.big(searchClock: searchClock), id: id)
            view.measure(width: width, viewportWidth: viewportWidth, coarse: coarse)
            return view
        }
    }
    @discardableResult public mutating func installLargeGrid(_ prepared: UIDataGridView, at time: Double) -> Bool {
        guard mounted, deferLargeGrid, kind == .large, view == nil, prepared.id == id, accepts(time) else {
            return false
        }
        lastTime = time
        view = prepared
        reprepare()
        return true
    }
    mutating func collectProvider() {
        guard var server = provider else { return }
        let effects = server.takeEffects()
        provider = server
        for effect in effects { if case .grid(let grid) = effect { pending.append(.model(grid)) } }
    }
    /// Returns true when the provider received a model proposal.
    @discardableResult mutating func collect() -> Bool {
        guard var view else { return false }
        let effects = view.takeEffects()
        self.view = view
        if var server = provider {
            var modelEffects: [UIDataGrid.Effect] = []
            for effect in effects {
                if case .model(let model) = effect {
                    modelEffects.append(model)
                } else {
                    pending.append(effect)
                }
            }
            server.grid = view.model
            _ = server.consumeGridEffects(modelEffects, at: lastTime)
            provider = server
            self.view?.model = server.grid
            collectProvider()
            return !modelEffects.isEmpty
        }
        pending.append(contentsOf: effects)
        return false
    }
    public mutating func takeEffects() -> [UIDataGridView.Effect] {
        collect()
        let result = pending
        pending.removeAll(keepingCapacity: true)
        return result
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout DisplayList
    ) {
        guard body == self.body else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun(title, .text, style: TextStyle(bold: true))], 14, false))
        for (index, line) in descriptionLines.enumerated() {
            list.text(
                line, body.x, body.y + 44 + Double(index) * 16, body.width, size: 11, ink: .muted)
        }
        if kind == .server, let provider {
            let h = coarse ? 36.0 : 28.0, y = body.y + contentY, wraps = body.width < 340,
                segmentWidth = min(220, max(0, body.width - (wraps ? 0 : 150)))
            UIControls.button(
                "Pages", in: Rect(body.x, y, segmentWidth * 0.38, h),
                variant: provider.mode == .pages ? .primary : .ghost,
                state: focused == id + ".provider.pages" ? .focused : .normal,
                action: available ? .choose : nil, value: id + ".provider.pages", into: &list)
            UIControls.button(
                "Infinite scroll",
                in: Rect(body.x + segmentWidth * 0.38, y, segmentWidth * 0.62, h),
                variant: provider.mode == .infinite ? .primary : .ghost,
                state: focused == id + ".provider.infinite" ? .focused : .normal,
                action: available ? .choose : nil, value: id + ".provider.infinite", into: &list)
            UIControls.toggle(
                "Fail requests", on: provider.fail,
                in: Rect(
                    wraps ? body.x : body.x + segmentWidth + 8, wraps ? y + h + 6 : y,
                    wraps ? min(140, body.width) : max(0, min(140, body.width - segmentWidth - 8)),
                    h),
                state: available
                    ? (focused == id + ".provider.fail" ? .focused : .normal) : .disabled,
                action: .toggle, value: id + ".provider.fail", into: &list)
            let statusY = wraps ? y + 2 * (h + 6) : body.width < 620 ? y + h + 6 : y + 6,
                statusX = body.width < 620 ? body.x : body.x + segmentWidth + 156
            let selection =
                provider.grid.selection.mode == .exclude
                ? " · selection: all except \(provider.grid.selection.keys.count) (\(provider.grid.selectedCount))"
                : provider.grid.selectedCount > 0
                    ? " · \(provider.grid.selectedCount) selected" : ""
            list.text(
                "\(provider.trips) round trips · \(provider.grid.projection.total) matching on the server"
                    + selection, statusX, statusY, max(0, body.x + body.width - statusX), size: 11,
                ink: .muted, mono: true)
        }
        if deferLargeGrid, kind == .large, view == nil {
            list.text("Loading rows…", body.x, body.y + contentY, body.width, size: 12, ink: .muted)
        }
        view?.draw(focused: focused, hovered: hovered, nativeInputs: nativeInputs, into: &list)
    }
    public func drawOverlays(
        viewport: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout DisplayList
    ) {
        view?.drawOverlays(
            viewport: viewport, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
            into: &list)
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        guard let view else { return hits }
        let toolbar = Set(view.navigationToolbarIDs),
            selected =
                view.focusedID.flatMap { toolbar.contains($0) ? $0 : nil }
                ?? view.id(for: .init(.filterMode, value: view.filterMode.rawValue))
        let cursor = view.cursor.map { view.id(for: .init(.cell, row: $0.row, column: $0.column)) }
        return hits.filter { hit in
            if toolbar.contains(hit.value) { return hit.value == selected }
            if hit.value.hasPrefix(id + ".cell.") {
                return hit.value == cursor || cursor == nil && hit.value == view.firstCellID
            }
            return hit.accessibility.hidden != true
        }
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard mounted, accepts(time), available else { return false }
        lastTime = time
        if value.hasPrefix(id + ".provider."), var provider {
            switch value {
            case id + ".provider.pages": _ = provider.setMode(.pages, at: time)
            case id + ".provider.infinite": _ = provider.setMode(.infinite, at: time)
            case id + ".provider.fail": provider.setFail(!provider.fail)
            default: return false
            }
            self.provider = provider
            view?.model = provider.grid
            reprepare()
            return true
        }
        let accepted = view?.activate(value, at: time) ?? false
        collect()
        if accepted { reprepare() }
        return accepted
    }
    mutating func reprepare() {
        prepare(
            in: body, viewport: viewport, at: lastTime, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false, caretAtStart: Bool = false,
        caretAtEnd: Bool = false
    ) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        if focused?.hasPrefix(id + ".provider.") == true, (key == "Enter" || key == " "),
            !isEditing, !isComposing
        {
            return activate(focused!, at: time)
        }
        let result =
            view?.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing, caretAtStart: caretAtStart, caretAtEnd: caretAtEnd)
            ?? false
        collect()
        if result { reprepare() }
        return result
    }
    @discardableResult public mutating func updateField(
        id: String, text: String, at time: Double, isComposing: Bool = false,
        generation: UInt64? = nil
    ) -> Bool {
        guard accepts(time) else { return false }
        let accepted =
            view?.updateField(
                id: id, text: text, at: time, isComposing: isComposing, generation: generation)
            ?? false
        if accepted {
            lastTime = time
            collect()
            reprepare()
        }
        return accepted
    }
    @discardableResult public mutating func commitField(
        id: String, at time: Double, generation: UInt64? = nil
    ) -> Bool {
        guard accepts(time) else { return false }
        let accepted = view?.commitField(id: id, at: time, generation: generation) ?? false
        lastTime = time
        collect()
        reprepare()
        return accepted
    }
    @discardableResult public mutating func cancelField(
        id: String, at time: Double, generation: UInt64? = nil
    ) -> Bool {
        guard accepts(time) else { return false }
        let accepted = view?.cancelField(id: id, at: time, generation: generation) ?? false
        lastTime = time
        collect()
        reprepare()
        return accepted
    }
    @discardableResult public mutating func acknowledgeFocus(id: String, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        if [
            self.id + ".provider.pages", self.id + ".provider.infinite", self.id + ".provider.fail",
        ].contains(id) {
            return true
        }
        return view?.acknowledgeFocus(id: id, at: time) ?? false
    }
    @discardableResult public mutating func acknowledgeExport(
        generation: UInt64, success: Bool, at time: Double
    ) -> Bool {
        guard mounted, accepts(time) else { return false }
        let result =
            view?.model.acknowledgeExport(generation: generation, success: success) ?? false
        if result {
            lastTime = time
            collect()
        }
        return result
    }
    @discardableResult public mutating func pointerDown(
        _ value: String, x: Double, y: Double, in body: Rect, at time: Double, touch: Bool = false,
        clickCount: Int = 1, modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard body == self.body, accepts(time) else { return false }
        let result =
            view?.pointerDown(
                value, x: x, y: y, touch: touch, clickCount: clickCount, modifiers: modifiers,
                at: time) ?? false
        if result {
            lastTime = time
            collect()
        }
        return result
    }
    @discardableResult public mutating func pointerMove(
        x: Double, y: Double, in body: Rect, at time: Double
    ) -> Bool {
        guard body == self.body, accepts(time) else { return false }
        let result = view?.pointerMove(x: x, y: y, at: time) ?? false
        if result {
            lastTime = time
            collect()
            reprepare()
        }
        return result
    }
    @discardableResult public mutating func pointerUp(
        x: Double, y: Double, in body: Rect, at time: Double, cancelled: Bool = false
    ) -> Bool {
        guard body == self.body, accepts(time) else { return false }
        let result = view?.pointerUp(x: x, y: y, at: time, cancelled: cancelled) ?? false
        if result {
            lastTime = time
            collect()
            reprepare()
        }
        return result
    }
    public mutating func cancelPointer(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        view?.cancelPointer(at: time)
        collect()
    }
    public mutating func dismissOverlays(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        view?.dismissOverlays(at: time)
        collect()
    }
    /// Controlled hosts replace the acknowledged model using the same native
    /// presentation owner; this is also the data-adapter boundary.
    public mutating func synchronize(model: UIDataGrid, at time: Double) {
        guard mounted, accepts(time), view != nil else { return }
        lastTime = time
        view?.model = model
        collect()
        reprepare()
    }
    @discardableResult public mutating func undoDelete(generation: UInt64, at time: Double) -> Bool
    {
        guard accepts(time) else { return false }
        let result = view?.undoDelete(generation: generation, at: time) ?? false
        if result {
            lastTime = time
            collect()
            reprepare()
        }
        return result
    }
    public mutating func scrollResult(
        by delta: Double, horizontal: Double = 0, x: Double, y: Double, at time: Double
    ) -> UIDataGridView.ScrollResult {
        guard accepts(time), delta.isFinite, horizontal.isFinite, x.isFinite, y.isFinite else {
            return .init(
                remainderVertical: delta.isFinite ? delta : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        }
        let previousHeight = view?.height
        let result =
            view?.scrollResult(
                by: delta, horizontal: horizontal, x: x, y: y, at: time)
            ?? .init(
                remainderVertical: delta.isFinite ? delta : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        lastTime = time
        let providerChanged = collect()
        if result.handled, providerChanged || view?.height != previousHeight
            || provider?.nextDeadline.map({ $0 <= time }) == true
        {
            reprepare()
        }
        return result
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        view?.dispose(at: time)
        if var provider {
            if let view { provider.grid = view.model }
            _ = provider.cancel(at: time)
            self.provider = provider
            collectProvider()
        }
        mounted = false
        available = false
        collect()
        pending.removeAll {
            switch $0 {
            case .focus, .model(.export): return true
            default: return false
            }
        }
    }
}
