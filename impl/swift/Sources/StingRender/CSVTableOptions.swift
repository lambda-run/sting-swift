import Foundation

public struct CSVTableOptions: Hashable, Sendable {
    public enum Direction: Hashable, Sendable { case ascending, descending }

    public struct Sort: Hashable, Sendable {
        public let column: Int
        public let direction: Direction

        public init(column: Int, direction: Direction) {
            self.column = column
            self.direction = direction
        }
    }

    public var sort: Sort?
    public private(set) var filters: [Int: String] = [:]
    public var isEmpty: Bool { sort == nil && filters.isEmpty }

    public init() {}

    public mutating func setFilter(_ query: String, for column: Int) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        filters[column] = text.isEmpty ? nil : text
    }

    public mutating func clearFilters() { filters.removeAll() }

    func apply(to document: CSVDocument, numericColumns: Set<Int>) -> CSVDocument {
        guard let header = document.records.first else { return document }
        let columns = 0..<document.columnCount
        let filters = filters.filter { columns.contains($0.key) }
        let sort = sort.flatMap { columns.contains($0.column) ? $0 : nil }
        if filters.isEmpty && sort == nil { return document }

        var rows = document.records.dropFirst().filter { record in
            filters.allSatisfy { column, query in
                record.indices.contains(column)
                    && record[column].localizedCaseInsensitiveContains(query)
            }
        }
        if let sort {
            let numeric = numericColumns.contains(sort.column)
            var keyed = rows.enumerated().map { index, record in
                let value = record.indices.contains(sort.column) ? record[sort.column] : ""
                return (
                    index: index, value: value, number: numeric ? CSVNumbers.decimal(value) : nil
                )
            }
            keyed.sort { left, right in
                if left.value.isEmpty != right.value.isEmpty { return right.value.isEmpty }
                let order: ComparisonResult
                if let a = left.number, let b = right.number {
                    order = a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
                } else {
                    // Keep values outside Decimal's range separate to preserve a consistent order.
                    if (left.number == nil) != (right.number == nil) { return right.number == nil }
                    order = left.value.localizedStandardCompare(right.value)
                }
                if order == .orderedSame { return left.index < right.index }
                return order
                    == (sort.direction == .ascending ? .orderedAscending : .orderedDescending)
            }
            rows = keyed.map { rows[$0.index] }
        }
        return CSVDocument(projecting: document, records: [header] + rows)
    }
}

public struct CSVColumnControl: ControlTargetValue, Sendable {
    public let owner: String
    public let column: Int
}
