import CoreText
import Foundation
import OneShotUI

struct CSVDocument: Sendable {
    enum ParseError: LocalizedError, Sendable {
        case unexpectedQuote(Int)
        case afterQuote(Int)
        case unclosedQuote(Int)

        var errorDescription: String? {
            switch self {
            case .unexpectedQuote(let row): "Unexpected quote in CSV record \(row)."
            case .afterQuote(let row):
                "Expected a comma or line break after a quote in record \(row)."
            case .unclosedQuote(let row): "Unclosed quoted field in CSV record \(row)."
            }
        }
    }

    private enum FieldState { case start, unquoted, quoted, closed }

    let records: [[String]]
    let columnCount: Int
    let isPartial: Bool
    let cellCount: Int

    func title(_ column: Int) -> String {
        if let headers = records.first, column < headers.count, !headers[column].isEmpty {
            return headers[column]
        }
        return "Column \(column + 1)"
    }

    init(projecting source: CSVDocument, records: [[String]]) {
        self.records = records
        columnCount = source.columnCount
        isPartial = source.isPartial
        cellCount = records.reduce(0) { $0 + $1.count }
    }

    init(_ source: String, partial: Bool, maximumCells: Int = 250_000) throws(ParseError) {
        var records: [[String]] = [], record: [String] = [], field: [UInt8] = []
        var state = FieldState.start
        var cells = 0, columns = 0
        var skipLF = false, reachedLimit = false

        func finishField() -> Bool {
            guard cells < maximumCells else { return false }
            record.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
            cells += 1
            state = .start
            return true
        }

        func finishRecord() {
            columns = max(columns, record.count)
            records.append(record)
            record = []
        }

        let bytes = source.utf8
        let bomLength = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        scan: for byte in bytes.dropFirst(bomLength) {
            if skipLF {
                skipLF = false
                if byte == 0x0A { continue }
            }
            if state == .quoted {
                if byte == 0x22 { state = .closed } else { field.append(byte) }
                continue
            }
            switch byte {
            case 0x22:
                switch state {
                case .start: state = .quoted
                case .closed:
                    field.append(byte)
                    state = .quoted
                default: throw .unexpectedQuote(records.count + 1)
                }
            case 0x2C, 0x0A, 0x0D:
                guard finishField() else {
                    reachedLimit = true
                    break scan
                }
                if byte != 0x2C {
                    finishRecord()
                    skipLF = byte == 0x0D
                }
            default:
                guard state != .closed else { throw .afterQuote(records.count + 1) }
                field.append(byte)
                state = .unquoted
            }
        }
        // A byte-limited file may end in the middle of any field, even an unquoted one.
        if !partial && !reachedLimit {
            if state == .quoted { throw .unclosedQuote(records.count + 1) }
            if state != .start || !record.isEmpty {
                if finishField() { finishRecord() } else { reachedLimit = true }
            }
        }
        self.records = records
        columnCount = columns
        isPartial = partial || reachedLimit
        cellCount = cells
    }
}

public struct CSVViewport: Codable, Sendable {
    struct VisibleRow: Codable, Sendable {
        let index: Int
        let top, bottom: Double
    }

    public let owner: String?
    public let rect: Rect
    let maximumX, maximumY: Double
    let dataX, offsetX: Double
    let offsetY, bodyHeight: Double
    let rowOffsets: [Double]
    let rowCount, columnCount: Int
    let columns: CSVColumns
    var visibleRows: [VisibleRow]
    public let columnDividers: [CSVColumnDivider]

    public func columnDivider(atX x: Double, y: Double) -> CSVColumnDivider? {
        columnDividers.first { $0.rect.contains(x, y) }
    }

    public var allCells: CSVSelection {
        CSVSelection(
            anchor: CSVCell(row: 0, column: 0),
            focus: CSVCell(row: rowCount - 1, column: columnCount - 1))
    }

    public func columnSelection(atX x: Double, y: Double, clickCount: Int) -> CSVSelection? {
        guard clickCount >= 2, columnDivider(atX: x, y: y) == nil,
            let header = cell(atX: x, y: y), header.row == 0
        else { return nil }
        return CSVSelection(anchor: header, focus: CSVCell(row: rowCount - 1, column: header.column))
    }

    public func cell(atX x: Double, y: Double, clamping: Bool = false) -> CSVCell? {
        guard x.isFinite, y.isFinite, let first = visibleRows.first, let last = visibleRows.last
        else { return nil }
        let right = min(rect.x + rect.width, dataX + columns.contentWidth - offsetX)
        if !clamping && (x < dataX || x >= right || y < first.top || y >= last.bottom) {
            return nil
        }
        let x = min(right.nextDown, max(dataX, x))
        let y = min(last.bottom.nextDown, max(first.top, y))
        guard let row = visibleRows.first(where: { y < $0.bottom }) else { return nil }
        let column = columns.column(at: x - dataX + offsetX)
        return CSVCell(row: row.index, column: column)
    }

    public func moving(_ current: CSVSelection?, dx: Int, dy: Int, extend: Bool)
        -> (selection: CSVSelection, x: Double, y: Double)
    {
        let start = current?.cursor ?? CSVCell(row: 0, column: 0)
        let cell = CSVCell(row: min(rowCount - 1, max(0, start.row + (current == nil ? 0 : dy))),
                           column: min(columnCount - 1, max(0, start.column + (current == nil ? 0 : dx))))
        func reveal(_ lower: Double, _ upper: Double, offset: Double, size: Double, limit: Double) -> Double {
            if lower < offset || upper - lower >= size { return min(limit, lower) }
            return min(limit, max(offset, upper - size))
        }
        let x = reveal(columns.offsets[cell.column], columns.offsets[cell.column + 1],
            offset: offsetX, size: rect.x + rect.width - dataX, limit: maximumX)
        let y = cell.row == 0 ? 0 : reveal(rowOffsets[cell.row - 1], rowOffsets[cell.row],
            offset: offsetY, size: bodyHeight, limit: maximumY)
        return (CSVSelection(anchor: extend ? current?.anchor ?? cell : cell, focus: cell), x, y)
    }

    public func scrolled(x: Double, y: Double, dx: Double, dy: Double) -> (x: Double, y: Double) {
        (
            min(maximumX, max(0, min(maximumX, max(0, x)) + dx)),
            min(maximumY, max(0, min(maximumY, max(0, y)) + dy))
        )
    }
}

private final class CSVTableLayout: Sendable {
    static let textSize = 12.0, lineHeight = 18.0, padding = 10.0
    static let headerControlWidth = 24.0
    static let maximumHeaderLines = 3

    let rowOffsets: [Double]
    let headerLines: Int
    private struct Cell: Hashable {
        let text: String
        let width: Double
    }
    private let wrapped: [Cell: [String]]
    private let textWidths: [Double]

    init(
        _ document: CSVDocument, numericColumns: Set<Int>, textWidths: [Double],
        headerControlWidth: Double
    ) {
        var wrapped: [Cell: [String]] = [:]
        func lineCount(_ value: String, width textWidth: Double) -> Int {
            let cell = Cell(text: value, width: textWidth)
            if let lines = wrapped[cell] { return lines.count }
            // A short printable ASCII value fits even at the font's widest advance.
            if Double(value.utf8.count) * Self.textSize <= textWidth,
                value.utf8.allSatisfy({ (32...126).contains($0) })
            {
                return 1
            }
            let lines = value.split(
                omittingEmptySubsequences: false, whereSeparator: \.isNewline
            )
            .flatMap {
                TextTypography.chunks(
                    String($0), width: textWidth, size: Self.textSize, mono: false
                ).map(\.text)
            }
            if lines.count > 1 {
                wrapped[cell] = lines
            }
            return max(1, lines.count)
        }
        var headerLines = 1
        for column in textWidths.indices {
            let headers = document.records[0]
            let width = textWidths[column] - headerControlWidth
            if width >= 128 && (column >= headers.count || headers[column].isEmpty) {
                continue
            }
            headerLines = max(headerLines, lineCount(document.title(column), width: width))
        }
        self.headerLines = min(Self.maximumHeaderLines, headerLines)
        var offsets = [0.0]
        offsets.reserveCapacity(document.records.count)
        for record in document.records.dropFirst() {
            var maximum = 1
            for (column, raw) in record.enumerated() {
                let value = numericColumns.contains(column) ? CSVNumbers.display(raw) : raw
                maximum = max(maximum, lineCount(value, width: textWidths[column]))
            }
            offsets.append(
                offsets[offsets.count - 1] + 8 + Double(maximum) * Self.lineHeight)
        }
        rowOffsets = offsets
        self.wrapped = wrapped
        self.textWidths = textWidths
    }

    func lines(_ value: String, column: Int, reservedWidth: Double = 0) -> [String] {
        wrapped[Cell(text: value, width: textWidths[column] - reservedWidth)] ?? [value]
    }

    func firstRow(endingAfter offset: Double) -> Int {
        var lower = 0, upper = rowOffsets.count - 1
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if rowOffsets[middle + 1] <= offset { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }
}

public enum CSVPreview {
    private static let toolbarHeight = 36.0
    private static let viewButtonWidth = 96.0

    private static func viewButton(in rect: Rect) -> Rect? {
        guard rect.width >= viewButtonWidth + 12, rect.height >= toolbarHeight else { return nil }
        return Rect(rect.x + rect.width - viewButtonWidth - 6, rect.y + 3, viewButtonWidth, 30)
    }

    public static func sourceContent(in rect: Rect) -> Rect {
        guard viewButton(in: rect) != nil else { return rect }
        return Rect(rect.x, rect.y + toolbarHeight, rect.width, rect.height - toolbarHeight)
    }

    static func drawViewButton(
        _ action: HitAction, owner: String, focused: Bool, in rect: Rect, into list: inout DisplayList
    ) {
        guard let button = viewButton(in: rect) else { return }
        UIControls.button(
            action == .resourceCSVTable ? "View table" : "View source", in: button,
            variant: .ghost, state: focused ? .focused : .normal, action: action,
            value: owner, into: &list)
    }

    private final class Table: @unchecked Sendable {
        let document: CSVDocument
        private let layouts = NSCache<NSArray, CSVTableLayout>()
        private let summaries = NSCache<SummaryKey, NSArray>()

        init(_ document: CSVDocument) {
            self.document = document
            layouts.countLimit = 2
            summaries.countLimit = 8
        }

        func summary(_ selection: CSVSelection, excluding identifierColumns: Set<Int>) -> [String] {
            let key = SummaryKey(selection)
            if let cached = summaries.object(forKey: key) as? [String] { return cached }
            guard selection.canSummarize(in: document) else { return [] }
            let labels = selection.statistics(in: document, excluding: identifierColumns)?.labels ?? []
            summaries.setObject(labels as NSArray, forKey: key)
            return labels
        }

        func layout(columns: CSVColumns, numericColumns: Set<Int>, headerControlWidth: Double)
            -> CSVTableLayout
        {
            let widths = (0..<document.columnCount).map { column in
                floor((columns.width(column) - 2 * CSVTableLayout.padding) / 8) * 8
            }
            let key = ([headerControlWidth] + widths) as NSArray
            if let layout = layouts.object(forKey: key) { return layout }
            let layout = CSVTableLayout(
                document, numericColumns: numericColumns, textWidths: widths,
                headerControlWidth: headerControlWidth)
            layouts.setObject(layout, forKey: key)
            return layout
        }
    }

    private final class SummaryKey: NSObject {
        let rows: ClosedRange<Int>
        let columns: ClosedRange<Int>
        let toggled: Set<CSVCell>

        init(_ selection: CSVSelection) {
            rows = selection.rows
            columns = selection.columns
            toggled = selection.toggled
        }

        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(rows)
            hasher.combine(columns)
            hasher.combine(toggled)
            return hasher.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? SummaryKey else { return false }
            return rows == other.rows && columns == other.columns && toggled == other.toggled
        }
    }

    private final class OptionsKey: NSObject {
        let options: CSVTableOptions

        init(_ options: CSVTableOptions) { self.options = options }
        override var hash: Int { options.hashValue }
        override func isEqual(_ object: Any?) -> Bool {
            (object as? OptionsKey)?.options == options
        }
    }

    private final class Entry: @unchecked Sendable {
        let source: String
        let partial: Bool
        let result: Result<Table, CSVDocument.ParseError>
        let numericColumns: Set<Int>
        let identifierColumns: Set<Int>
        private let projections = NSCache<OptionsKey, Table>()

        init(source: String, partial: Bool) {
            self.source = source
            self.partial = partial
            projections.countLimit = 2
            do {
                let document = try CSVDocument(source, partial: partial)
                result = .success(Table(document))
                let identifiers = CSVNumbers.identifierColumns(in: document)
                identifierColumns = identifiers
                numericColumns = CSVNumbers.columns(in: document, excluding: identifiers)
            } catch {
                result = .failure(error)
                identifierColumns = []
                numericColumns = []
            }
        }

        func table(_ base: Table, options: CSVTableOptions) -> Table {
            guard !options.isEmpty else { return base }
            let key = OptionsKey(options)
            if let cached = projections.object(forKey: key) { return cached }
            let table = Table(options.apply(to: base.document, numericColumns: numericColumns))
            projections.setObject(table, forKey: key)
            return table
        }
    }

    // NSCache synchronizes access internally and holds immutable entries.
    private final class Cache: @unchecked Sendable {
        let entries = NSCache<NSString, Entry>()

        init() {
            entries.countLimit = 8
            entries.totalCostLimit = 24 * 1024 * 1024
        }
    }

    private static let cache = Cache()

    private static func entry(for source: String, partial: Bool, id: String) -> Entry {
        let key = id as NSString
        let entry: Entry
        if let cached = cache.entries.object(forKey: key), cached.partial == partial,
            cached.source == source
        {
            entry = cached
        } else {
            entry = Entry(source: source, partial: partial)
            let document = try? entry.result.get().document
            let cost = source.utf8.count * 2 + (document?.cellCount ?? 0) * 32
            cache.entries.setObject(entry, forKey: key, cost: cost)
        }
        return entry
    }

    public static func copiedText(
        _ source: String, partial: Bool, id: String, selection: CSVSelection,
        options: CSVTableOptions = .init()
    ) -> String? {
        let entry = entry(for: source, partial: partial, id: id)
        guard let base = try? entry.result.get() else { return nil }
        return selection.text(in: entry.table(base, options: options).document)
    }

    public static func columnTitle(_ source: String, partial: Bool, id: String, column: Int)
        -> String?
    {
        guard let document = try? entry(for: source, partial: partial, id: id).result.get().document,
            (0..<document.columnCount).contains(column)
        else { return nil }
        return document.title(column)
    }

    public static func autoFitWidth(_ source: String, partial: Bool, id: String, column: Int)
        -> Double?
    {
        let entry = entry(for: source, partial: partial, id: id)
        guard let document = try? entry.result.get().document,
            (0..<document.columnCount).contains(column)
        else { return nil }
        let padding = 2 * CSVTableLayout.padding + 8
        let limit = CSVColumns.widthLimits.upperBound
        func measure(_ value: String) -> Double {
            value.split(whereSeparator: \.isNewline).reduce(0) { width, line in
                let attributed = TextTypography.attributed(
                    [StyledTextRun(String(line), .text)], size: CSVTableLayout.textSize)
                let measured = CTLineGetTypographicBounds(
                    CTLineCreateWithAttributedString(attributed), nil, nil, nil)
                return max(width, measured)
            }
        }
        var width = measure(document.title(column)) + CSVTableLayout.headerControlWidth
        let numeric = entry.numericColumns.contains(column)
        for record in document.records.dropFirst() where column < record.count {
            let raw = record[column]
            guard Double(raw.utf8.count) * CSVTableLayout.textSize * (numeric ? 1.5 : 1) >= width
            else { continue }
            width = max(width, measure(numeric ? CSVNumbers.display(raw) : raw))
            if width + padding >= limit { break }
        }
        return CSVColumns.clampedWidth(ceil(width + padding))
    }

    static func draw(
        _ source: String, partial: Bool, id: String, owner: String?, focused: Bool,
        in rect: Rect, scroll: Double, horizontalScroll: Double, selection: CSVSelection? = nil,
        widths: [Int: Double] = [:], resizeGuide: Double? = nil, showsSource: Bool = true, options: CSVTableOptions = .init(),
        into list: inout DisplayList
    ) {
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else {
            return
        }
        let entry = entry(for: source, partial: partial, id: id)
        let sourceOwner = showsSource ? owner : nil
        let sourceAction = sourceOwner.map {
            UIContentState.Action<HitAction>("View source", .resourceText, value: $0)
        }
        switch entry.result {
        case .failure(let error):
            UIContentState.draw(
                "Couldn’t display CSV", detail: error.localizedDescription, kind: .failure,
                in: rect, action: sourceAction, focused: focused, into: &list)
        case .success(let base):
            let document = base.document
            guard !document.records.isEmpty else {
                UIContentState.draw(
                    document.isPartial ? "No complete CSV records in preview" : "Empty CSV file",
                    detail: "", in: rect, action: sourceAction, focused: focused, into: &list)
                return
            }
            drawTable(
                entry.table(base, options: options), totalRows: document.records.count - 1,
                entry: entry, options: options, owner: owner, showsSource: showsSource, focused: focused, in: rect, scroll: scroll,
                horizontalScroll: horizontalScroll, selection: selection, widths: widths,
                resizeGuide: resizeGuide, into: &list)
        }
    }

    private static func drawTable(
        _ table: Table, totalRows: Int, entry: Entry, options: CSVTableOptions,
        owner: String?, showsSource: Bool, focused: Bool, in rect: Rect,
        scroll: Double, horizontalScroll: Double, selection: CSVSelection?, widths: [Int: Double],
        resizeGuide: Double?,
        into list: inout DisplayList
    ) {
        let document = table.document
        let rowCount = document.records.count - 1, columnCount = document.columnCount
        let gutter = max(48, 20 + Double(String(totalRows).count) * 7)
        let filtering = options.filters.keys.contains { (0..<columnCount).contains($0) }
        let rowSummary = filtering
            ? "\(rowCount) of \(totalRows) \(totalRows == 1 ? "row" : "rows")"
            : "\(rowCount) \(rowCount == 1 ? "row" : "rows")"
        let summary =
            (document.isPartial ? "Partial preview · " : "")
            + "\(rowSummary) · "
            + "\(columnCount) \(columnCount == 1 ? "column" : "columns")"
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        let firstHit = list.hits.count
        defer { list.clipHits(from: firstHit, to: rect) }
        let sourceWidth = owner == nil || !showsSource ? 0 : viewButtonWidth
        list.text(
            summary, rect.x + 12, rect.y + 10, rect.width - sourceWidth - 24, size: 11, ink: .muted)
        if showsSource, let owner {
            drawViewButton(.resourceText, owner: owner, focused: focused, in: rect, into: &list)
        }
        guard rect.width > gutter, rect.height > toolbarHeight else { return }
        let headerY = rect.y + toolbarHeight
        let grid = Rect(rect.x, headerY, rect.width, rect.height - toolbarHeight)
        let dataX = rect.x + gutter, dataWidth = rect.width - gutter
        let geometry = CSVColumns(count: columnCount, available: dataWidth, widths: widths)
        let numericColumns = entry.numericColumns
        let headerControlWidth = owner == nil ? 0 : CSVTableLayout.headerControlWidth
        let layout = table.layout(
            columns: geometry, numericColumns: numericColumns, headerControlWidth: headerControlWidth)
        let lineHeight = CSVTableLayout.lineHeight, padding = CSVTableLayout.padding
        let headerHeight = 10 + Double(layout.headerLines) * lineHeight
        let bodyY = headerY + headerHeight
        let body = Rect(rect.x, bodyY, rect.width, max(0, grid.height - headerHeight))
        let contentWidth = geometry.contentWidth
        let maximumX = max(0, contentWidth - dataWidth)
        let offsetX = min(maximumX, max(0, horizontalScroll.isFinite ? horizontalScroll : 0))
        let firstColumn = geometry.column(at: offsetX)
        let endColumn = geometry.column(at: (offsetX + dataWidth).nextDown) + 1
        let columns = firstColumn..<endColumn
        let contentHeight = layout.rowOffsets[rowCount]
        let maximumY = max(0, contentHeight - body.height)
        let offsetY = min(maximumY, max(0, scroll.isFinite ? scroll : 0))
        var visibleRows = [
            CSVViewport.VisibleRow(index: 0, top: headerY, bottom: min(bodyY, grid.y + grid.height))
        ]
        func highlight(row: Int, column: Int, in frame: Rect, into list: inout DisplayList) {
            if selection?.contains(CSVCell(row: row, column: column)) == true {
                list.fill(frame, .accent.opacity(0.28))
            }
        }

        let header = Rect(rect.x, headerY, rect.width, headerHeight)
        list.fill(header, .muted.opacity(0.10))
        list.text("#", rect.x + 10, headerY + 6, gutter - 20, size: 11, ink: .muted, mono: true)
        list.commands.append(.line(rect.x, bodyY, rect.x + rect.width, bodyY, 1, .line))
        func x(_ column: Int) -> Double { dataX + geometry.offsets[column] - offsetX }
        func drawLine(
            _ text: String, column: Int, y: Double, ink: Ink, reservedWidth: Double = 0,
            into list: inout DisplayList
        ) {
            let size = CSVTableLayout.textSize
            let frame = Rect(
                x(column) + padding, y, geometry.width(column) - 2 * padding - reservedWidth, size * 1.6)
            let command: DrawCommand =
                numericColumns.contains(column)
                ? .rightText(frame, text, size, ink, false) : .text(frame, text, size, ink, false)
            list.commands.append(command)
        }
        let dataRect = Rect(dataX, headerY, dataWidth, grid.height)
        var dividers: [CSVColumnDivider] = []
        list.commands.append(.clip(dataRect))
        for column in columns {
            highlight(
                row: 0, column: column,
                in: Rect(x(column), headerY, geometry.width(column), headerHeight),
                into: &list)
            let title = document.title(column)
            let lines = layout.lines(title, column: column, reservedWidth: headerControlWidth)
            for (index, line) in lines.prefix(layout.headerLines).enumerated() {
                let hasMore = index + 1 == layout.headerLines && lines.count > layout.headerLines
                drawLine(
                    line + (hasMore ? "…" : ""), column: column,
                    y: headerY + 5 + Double(index) * lineHeight, ink: .text,
                    reservedWidth: headerControlWidth, into: &list)
            }
            let edge = x(column + 1)
            if let owner {
                let button = Rect(edge - headerControlWidth - 6, headerY + 3, headerControlWidth, 22)
                drawColumnMenu(
                    column, title: title, owner: owner, options: options, in: button,
                    clippedTo: dataRect, into: &list)
            }
            if edge > dataX, edge <= dataRect.x + dataRect.width + 0.01 {
                let handle = Rect(edge - 5, headerY, 10, headerHeight).clipped(to: dataRect)
                dividers.append(
                    CSVColumnDivider(
                        column: column, rect: handle, x: edge, width: geometry.width(column)))
                list.commands.append(
                    .line(edge, headerY + 4, edge, bodyY - 4, 2, .muted.opacity(0.55)))
            }
            list.commands.append(.line(edge, bodyY, edge, grid.y + grid.height, 1, .line))
        }
        list.commands.append(.unclip)
        list.commands.append(.line(dataX, headerY, dataX, grid.y + grid.height, 1, .line))

        list.commands.append(.clip(body))
        let top = layout.firstRow(endingAfter: offsetY)
        let bodyBottom = body.y + body.height
        let end = body.height > 0 ? rowCount : top
        for row in top..<end {
            let rowY = body.y + layout.rowOffsets[row] - offsetY
            guard rowY < bodyBottom else { break }
            let rowHeight = layout.rowOffsets[row + 1] - layout.rowOffsets[row]
            let frame = Rect(body.x, rowY, body.width, rowHeight)
            visibleRows.append(
                .init(
                    index: row + 1, top: max(body.y, rowY),
                    bottom: min(bodyBottom, rowY + rowHeight)))
            if !row.isMultiple(of: 2) { list.fill(frame, .muted.opacity(0.06)) }
            list.commands.append(
                .line(
                    rect.x, frame.y + rowHeight, rect.x + rect.width, frame.y + rowHeight, 1, .line)
            )
            list.text(
                String(row + 1), rect.x + 10, frame.y + 5, gutter - 20, size: 11, ink: .muted,
                mono: true)
            list.commands.append(.clip(Rect(dataX, frame.y, dataWidth, rowHeight)))
            let record = document.records[row + 1]
            var labels = ["Row \(row + 1)"]
            for column in columns {
                highlight(
                    row: row + 1, column: column,
                    in: Rect(x(column), rowY, geometry.width(column), rowHeight),
                    into: &list)
                guard column < record.count else { continue }
                let value = record[column], numeric = numericColumns.contains(column)
                let lines = layout.lines(
                    numeric ? CSVNumbers.display(value) : value, column: column)
                let ink: Ink = numeric ? (value.hasPrefix("-") ? .danger : .syntaxNumber) : .text
                let textY = rowY + 4
                let first = min(lines.count, Int(max(0, floor((body.y - textY) / lineHeight))))
                let last = min(lines.count, Int(max(0, ceil((bodyBottom - textY) / lineHeight))))
                for index in first..<max(first, last) {
                    drawLine(
                        lines[index], column: column, y: textY + Double(index) * lineHeight,
                        ink: ink, into: &list)
                }
                labels.append(cellText(document.title(column)) + ": " + cellText(value))
            }
            list.commands.append(.unclip)
            let label = labels.joined(separator: ", ")
            list.hits.append(
                HitRegion(
                    frame.clipped(to: body), .feedbackStatus, label, accessibility: .init(label: label)))
        }
        list.commands.append(.unclip)
        if filtering && rowCount == 0 && body.height >= 30 {
            list.text("No rows match the filters", rect.x + 12, bodyY + 10, rect.width - 24,
                size: 12, ink: .muted)
        }
        UIControls.scrollIndicator(
            in: body, contentHeight: contentHeight, scroll: offsetY, into: &list)
        if maximumX > 0 {
            let width = min(dataWidth, max(18, dataWidth * dataWidth / contentWidth))
            let left = dataX + (dataWidth - width) * offsetX / maximumX
            list.commands.append(
                .rounded(Rect(left, grid.y + grid.height - 4, width, 2), 1, .muted.opacity(0.4)))
        }
        if list.csvViewports == nil { list.csvViewports = [] }
        if let resizeGuide {
            let guide = min(dataRect.x + dataRect.width - 1, max(dataX, resizeGuide))
            list.commands.append(.line(guide, grid.y, guide, grid.y + grid.height, 2, .accent))
        }
        if let selection {
            drawSelectionSummary(
                table.summary(selection, excluding: entry.identifierColumns),
                partial: document.isPartial, in: body,
                into: &list)
        }
        list.csvViewports?.append(
            CSVViewport(
                owner: owner, rect: grid, maximumX: maximumX,
                maximumY: maximumY, dataX: dataX, offsetX: offsetX,
                offsetY: offsetY, bodyHeight: body.height, rowOffsets: layout.rowOffsets,
                rowCount: document.records.count,
                columnCount: columnCount, columns: geometry, visibleRows: visibleRows,
                columnDividers: dividers
            ))
    }

    private static func drawColumnMenu(
        _ column: Int, title: String, owner: String, options: CSVTableOptions, in button: Rect,
        clippedTo dataRect: Rect, into list: inout DisplayList
    ) {
        let visible = button.clipped(to: dataRect)
        guard visible.width >= 12, visible.height >= 12 else { return }
        let direction = options.sort?.column == column ? options.sort?.direction : nil
        let filtered = options.filters[column] != nil
        let ink: Ink = direction != nil || filtered ? .accent : .muted
        list.commands.append(.rounded(button, 4, ink.opacity(0.12)))
        if let direction {
            list.text(direction == .ascending ? "↑" : "↓", button.x + 7, button.y + 2, 12,
                size: 13, ink: ink)
        } else {
            list.commands.append(.icon(Rect(button.x + 6, button.y + 5, 12, 12), .chevronDown, ink))
        }
        if filtered {
            list.commands.append(.rounded(Rect(button.x + 18, button.y + 2, 5, 5), 2.5, .accent))
        }
        let label = "Sort or filter \(cellText(title))"
            + (direction.map { $0 == .ascending ? ", sorted ascending" : ", sorted descending" } ?? "")
            + (filtered ? ", filtered" : "")
        list.hits.append(HitRegion(
            visible, .csvColumnMenu, CSVColumnControl(owner: owner, column: column).encoded,
            accessibility: .init(label: label, role: .popup)))
    }

    private static func drawSelectionSummary(
        _ labels: [String], partial: Bool, in body: Rect, into list: inout DisplayList
    ) {
        guard !labels.isEmpty else { return }
        let margin = 10.0, padding = 10.0, size = 11.0, lineHeight = 16.0
        let available = body.width - 2 * (margin + padding)
        guard available > 0 else { return }
        let parts = partial ? labels + ["Preview only"] : labels
        let summary = parts.joined(separator: "  ·  ")
        func measure(_ text: String) -> Double {
            let attributed = TextTypography.attributed([StyledTextRun(text, .text)], size: size)
            return ceil(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed), nil, nil, nil))
        }
        let width = measure(summary)
        let rows = width <= available ? [summary] : parts
        let textWidth = rows.count == 1 ? width : min(available, rows.map(measure).max() ?? 0)
        let height = Double(rows.count) * lineHeight + 8
        guard height + 2 * margin <= body.height else { return }
        let frame = Rect(
            body.x + body.width - margin - textWidth - 2 * padding,
            body.y + body.height - margin - height, textWidth + 2 * padding, height)
        list.commands.append(.rounded(frame, 8, .opaquePanel))
        list.commands.append(.roundedStroke(frame, 8, 1, .line))
        for (index, row) in rows.enumerated() {
            list.text(row, frame.x + padding, frame.y + 4 + Double(index) * lineHeight,
                textWidth, size: size, ink: .text)
        }
        list.hits.append(
            HitRegion(frame, .feedbackStatus, summary, accessibility: .init(label: "CSV selection statistics")))
    }

    private static func cellText(_ value: String) -> String {
        let prefix = value.prefix(160)
        let text = prefix.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .joined(separator: " ↵ ")
        return text + (prefix.endIndex == value.endIndex ? "" : "…")
    }
}
