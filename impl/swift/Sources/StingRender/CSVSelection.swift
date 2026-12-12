import Foundation

public struct CSVCell: Hashable, Sendable {
    public let row: Int
    public let column: Int

    public init(row: Int, column: Int) {
        self.row = row
        self.column = column
    }
}

public struct CSVSelection: Equatable, Sendable {
    public let anchor: CSVCell
    public var focus: CSVCell
    public var isAdjusting = false
    private(set) var toggled: Set<CSVCell> = []
    private var lastClicked: CSVCell?
    public var cursor: CSVCell { lastClicked ?? focus }

    public init(anchor: CSVCell, focus: CSVCell? = nil) {
        self.anchor = anchor
        self.focus = focus ?? anchor
    }

    var rows: ClosedRange<Int> { min(anchor.row, focus.row)...max(anchor.row, focus.row) }
    var columns: ClosedRange<Int> {
        min(anchor.column, focus.column)...max(anchor.column, focus.column)
    }

    func contains(_ cell: CSVCell) -> Bool {
        (rows.contains(cell.row) && columns.contains(cell.column)) != toggled.contains(cell)
    }

    public static func clicking(_ cell: CSVCell, current: Self?, toggle: Bool, extend: Bool) -> Self? {
        guard toggle, var selection = current else {
            return Self(anchor: extend ? current?.anchor ?? cell : cell, focus: cell)
        }
        if !selection.toggled.insert(cell).inserted { selection.toggled.remove(cell) }
        selection.lastClicked = cell
        // Avoid enumerating a whole selected column just to toggle one cell.
        let (baseCount, overflow) = selection.rows.count.multipliedReportingOverflow(by: selection.columns.count)
        if !overflow, selection.toggled.count == baseCount,
            selection.toggled.allSatisfy({ selection.rows.contains($0.row) && selection.columns.contains($0.column) })
        { return nil }
        return selection
    }

    private var addedCells: [CSVCell] {
        toggled.filter { !rows.contains($0.row) || !columns.contains($0.column) }
            .sorted { ($0.row, $0.column) < ($1.row, $1.column) }
    }

    func canSummarize(in document: CSVDocument) -> Bool {
        guard isAdjusting else { return true }
        guard let rows = rows.clamped(to: document.records.indices),
            let columns = columns.clamped(to: 0..<document.columnCount)
        else { return false }
        // Large ranges settle on mouse-up so sorting for the median cannot stall pointer tracking.
        return rows.count <= 4_096 / columns.count
    }

    func statistics(in document: CSVDocument, excluding identifiers: Set<Int>)
        -> CSVSelectionStatistics?
    {
        guard let rows = rows.clamped(to: 1..<max(1, document.records.count)),
            let columns = columns.clamped(to: 0..<document.columnCount)
        else { return Self.statistics(addedValues(in: document, excluding: identifiers)) }
        var values = addedValues(in: document, excluding: identifiers)
        for row in rows {
            let record = document.records[row]
            guard let present = columns.clamped(to: record.indices) else { continue }
            for column in present where !identifiers.contains(column) && !toggled.contains(CSVCell(row: row, column: column)) {
                if let value = CSVNumbers.decimal(record[column]) { values.append(value) }
            }
        }
        return Self.statistics(values)
    }

    private func addedValues(in document: CSVDocument, excluding identifiers: Set<Int>) -> [Decimal] {
        addedCells.compactMap { cell in
            guard cell.row > 0, document.records.indices.contains(cell.row),
                document.records[cell.row].indices.contains(cell.column), !identifiers.contains(cell.column)
            else { return nil }
            return CSVNumbers.decimal(document.records[cell.row][cell.column])
        }
    }

    private static func statistics(_ numbers: [Decimal]) -> CSVSelectionStatistics? {
        var values = numbers
        guard !values.isEmpty else { return nil }
        let sum = values.reduce(.zero, +)
        values.sort()
        let middle = values.count / 2
        let median = values.count.isMultiple(of: 2)
            ? values[middle - 1] / 2 + values[middle] / 2 : values[middle]
        return CSVSelectionStatistics(sum: sum, average: sum / Decimal(values.count), median: median)
    }

    func text(in document: CSVDocument) -> String? {
        guard let rows = rows.clamped(to: document.records.indices),
            let columns = columns.clamped(to: 0..<document.columnCount)
        else { return nil }
        if toggled.isEmpty, rows.count == 1 && columns.count == 1 {
            let record = document.records[rows.lowerBound]
            return record.indices.contains(columns.lowerBound) ? record[columns.lowerBound] : ""
        }
        // A sparse file can imply a much larger rectangle than the CSV itself.
        let byteLimit = 8 * 1024 * 1024
        guard rows.count <= (byteLimit + 1) / columns.count else { return nil }
        let extraByRow = Dictionary(grouping: addedCells, by: \.row)
        let selectedRows = extraByRow.isEmpty ? AnySequence(rows) : AnySequence(Set(rows).union(extraByRow.keys).sorted())
        var text = "", byteCount = 0, previousRow: Int?
        for row in selectedRows where document.records.indices.contains(row) {
            let record = document.records[row]
            let extra = extraByRow[row]?.map(\.column) ?? []
            let selected: AnySequence<Int>
            if !rows.contains(row) { selected = AnySequence(extra) }
            else if extra.isEmpty { selected = AnySequence(columns) }
            else { selected = AnySequence((Array(columns) + extra).sorted()) }
            for column in selected {
                guard column >= 0, column < document.columnCount, contains(CSVCell(row: row, column: column)) else { continue }
                if let previousRow {
                    text.append(previousRow == row ? "\t" : "\n")
                    byteCount += 1
                }
                previousRow = row
                guard column < record.count else { continue }
                let value = record[column]
                let field =
                    value.utf8.contains(where: { $0 == 9 || $0 == 10 || $0 == 13 || $0 == 34 })
                    ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
                byteCount += field.utf8.count
                guard byteCount <= byteLimit else { return nil }
                text += field
            }
        }
        return byteCount <= byteLimit ? text : nil
    }
}

struct CSVSelectionStatistics: Equatable, Sendable {
    let sum, average, median: Decimal

    var labels: [String] {
        ["Sum \(Self.format(sum))", "Avg \(Self.format(average))", "Median \(Self.format(median))"]
    }

    private static func format(_ number: Decimal) -> String {
        guard number.isFinite else { return "—" }
        let style = Decimal.FormatStyle.number.precision(.significantDigits(1...10))
        let text = number.formatted(style)
        return text.count > 18 ? number.formatted(style.notation(.scientific)) : text
    }
}

private extension ClosedRange<Int> {
    func clamped(to bounds: Range<Int>) -> ClosedRange<Int>? {
        let low = Swift.max(lowerBound, bounds.lowerBound)
        let high = Swift.min(upperBound, bounds.upperBound - 1)
        return low <= high ? low...high : nil
    }
}
