import Foundation

enum CSVNumbers {
    private enum Column { case empty, numeric, text }

    static func identifierColumns(in document: CSVDocument) -> Set<Int> {
        guard let header = document.records.first else { return [] }
        let identifiers: Set<String> = [
            "id", "identifier", "code", "zip", "postal", "postcode", "phone",
        ]
        return Set(header.indices.filter { index in
            header[index].lowercased().split { !$0.isLetter && !$0.isNumber }
                .contains { identifiers.contains(String($0)) }
        })
    }

    static func columns(in document: CSVDocument, excluding identifiers: Set<Int>) -> Set<Int> {
        var columns = Array(repeating: Column.empty, count: document.columnCount)
        for index in identifiers { columns[index] = .text }
        for record in document.records.dropFirst() {
            for (column, value) in record.enumerated()
            where columns[column] != .text && !value.isEmpty {
                columns[column] = isNumber(value) ? .numeric : .text
            }
        }
        return Set(columns.indices.filter { columns[$0] == .numeric })
    }

    private static let decimalLocale = Locale(identifier: "en_US_POSIX")

    static func decimal(_ value: String) -> Decimal? {
        guard isNumber(value), let number = Decimal(string: value, locale: decimalLocale),
            number.isFinite
        else { return nil }
        return number
    }

    private static func isNumber(_ value: String) -> Bool {
        let digits = value.utf8.dropFirst(value.hasPrefix("-") || value.hasPrefix("+") ? 1 : 0)
        let parts = digits.split(separator: 46, omittingEmptySubsequences: false)
        guard let whole = parts.first, parts.count <= 2, whole.first != 48 || whole.count == 1
        else {
            return false
        }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { (48...57).contains($0) } }
    }

    /// Group the integer digits without converting the original decimal value to a floating-point number.
    static func display(_ value: String) -> String {
        guard value.utf8.count > 3 else { return value }
        let start =
            value.hasPrefix("-") || value.hasPrefix("+")
            ? value.index(after: value.startIndex) : value.startIndex
        let decimal = value.firstIndex(of: ".") ?? value.endIndex
        let whole = value[start..<decimal]
        guard whole.utf8.count > 3 else { return value }
        var groups: [Substring] = []
        var end = whole.endIndex
        while end > whole.startIndex {
            let beginning =
                whole.index(end, offsetBy: -3, limitedBy: whole.startIndex) ?? whole.startIndex
            groups.append(whole[beginning..<end])
            end = beginning
        }
        return String(value[..<start]) + groups.reversed().joined(separator: ",")
            + value[decimal...]
    }
}
